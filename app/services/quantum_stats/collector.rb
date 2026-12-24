module QuantumStats
  # Reads the current on-chain picture for the quantum-resistant lock script.
  #
  # The explorer keeps one row per address with its aggregated balance, live cell
  # count and DAO deposit, so the current numbers are cheap aggregates over
  # `addresses`. Historical days (used by the backfill task) instead reconstruct
  # "live at end of day" from `cell_outputs`.
  class Collector
    # User locks from https://github.com/nervosnetwork/quantum-resistant-lock-script#deployment
    # The locks on the deployment cells themselves are not user locks.
    DEPLOYMENTS = {
      "mainnet" => {
        code_hash: "0x302d35982f865ebcbedb9a9360e40530ed32adb8e10b42fbbe70d8312ff7cedf",
        hash_type: "type",
      }.freeze,
      "testnet" => {
        code_hash: "0x147ecbb5c5127d982ee1362d2c2bb4267803da2eb006d150e88af6caaa0a7eaf",
        hash_type: "data2",
      }.freeze,
    }.freeze
    CACHE_TTL = 10.minutes

    def self.deployment
      DEPLOYMENTS.fetch(ENV.fetch("CKB_NET_MODE"))
    end

    def self.sphincs_lock?(lock)
      script = deployment
      script[:code_hash].casecmp?(lock.code_hash) &&
        lock.hash_type == script[:hash_type] &&
        lock.args.match?(/\A0x[0-9a-f]{64}\z/i)
    end

    def current
      cache_key = "quantum_stats/current/v2/#{ENV.fetch('CKB_NET_MODE')}"
      Rails.cache.fetch(cache_key, expires_in: CACHE_TTL) { compute }
    end

    # Persist yesterday's end-of-day state; safe to run more than once.
    def snapshot!(date = Date.yesterday)
      snapshot_historical!(date)
    end

    # Rebuild one historical day from `cell_outputs`.
    def snapshot_historical!(date)
      cutoff_ms = date.next_day.beginning_of_day.to_i * 1000
      capacity, dao_capacity, live_cells, addresses = historical_totals(cutoff_ms)
      save_snapshot!(
        date,
        sphincs_capacity: capacity,
        sphincs_dao_capacity: dao_capacity,
        sphincs_live_cells_count: live_cells,
        sphincs_addresses_count: addresses,
        circulating_supply: historical_circulating_supply(date),
      )
    end

    def compute
      ApplicationRecord.transaction(isolation: :repeatable_read) do
        capacity, dao_capacity, live_cells, addresses = totals
        block_number = Block.recent.pick(:number)
        circulating = circulating_supply(block_number)

        {
          sphincs_capacity: capacity,
          sphincs_dao_capacity: dao_capacity,
          sphincs_live_cells_count: live_cells,
          sphincs_addresses_count: addresses,
          circulating_supply: circulating,
          circulation_ratio: ratio(capacity, circulating),
          block_number: block_number,
          updated_at: Time.current,
        }
      end
    end

    private

    def save_snapshot!(date, numbers)
      record = QuantumStatistic.find_or_initialize_by(stat_date: date)
      record.update!(
        sphincs_capacity: numbers[:sphincs_capacity],
        sphincs_dao_capacity: numbers[:sphincs_dao_capacity],
        circulating_supply: numbers[:circulating_supply],
        sphincs_addresses_count: numbers[:sphincs_addresses_count],
        sphincs_live_cells_count: numbers[:sphincs_live_cells_count],
      )
      record
    end

    def sphincs_lock_scripts
      LockScript.where(self.class.deployment).where("length(args) = 66")
    end

    def totals
      row = Address.where(lock_script_id: sphincs_lock_scripts.select(:id)).pick(
        Arel.sql("COALESCE(SUM(balance), 0)"),
        Arel.sql("COALESCE(SUM(live_cells_count), 0)"),
        Arel.sql("COUNT(*) FILTER (WHERE balance > 0)"),
      )
      capacity, live_cells, addresses = to_ints(row)
      dao_capacity = CellOutput.live.
        where(lock_script_id: sphincs_lock_scripts.select(:id)).
        where(cell_type: %i[nervos_dao_deposit nervos_dao_withdrawing]).
        sum(:capacity).to_i
      [capacity, dao_capacity, live_cells, addresses]
    end

    def historical_totals(cutoff_ms)
      # `cell_outputs.lock_script_id` is indexed, and a cell counts when it existed
      # before the next local midnight and had not been spent by then.
      row = CellOutput.
        where(lock_script_id: sphincs_lock_scripts.select(:id)).
        where(status: %i[live dead]).
        where("cell_outputs.block_timestamp < ?", cutoff_ms).
        where("cell_outputs.status = ? OR cell_outputs.consumed_block_timestamp >= ?",
              CellOutput.statuses[:live], cutoff_ms).
        pick(
          Arel.sql("COALESCE(SUM(cell_outputs.capacity), 0)"),
          Arel.sql("COALESCE(SUM(CASE WHEN cell_outputs.cell_type IN (#{CellOutput.cell_types[:nervos_dao_deposit]}, #{CellOutput.cell_types[:nervos_dao_withdrawing]}) THEN cell_outputs.capacity ELSE 0 END), 0)"),
          Arel.sql("COUNT(*)"),
          Arel.sql("COUNT(DISTINCT cell_outputs.address_id)"),
        )
      to_ints(row)
    end

    def to_ints(row)
      return [ 0, 0, 0, 0 ] if row.blank?

      row.map(&:to_i)
    end

    def circulating_supply(tip_number)
      MarketData.new(indicator: "circulating_supply", tip_block_number: tip_number, unit: "shannon").call.to_i
    end

    def historical_circulating_supply(date)
      stat = DailyStatistic.find_by(created_at_unixtimestamp: date.beginning_of_day.to_i)
      raise "daily statistic missing for #{date}" unless stat&.circulating_supply

      stat.circulating_supply.to_i
    end

    def ratio(capacity, circulating)
      return BigDecimal(0) if circulating.to_d.zero?

      (capacity.to_d / circulating.to_d).round(12)
    end
  end
end
