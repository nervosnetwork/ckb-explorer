module QuantumStats
  # Reads the current on-chain picture for the quantum-resistant lock script.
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

    class MissingSupply < RuntimeError; end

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
      cache_key = "quantum_stats/current/v3/#{ENV.fetch('CKB_NET_MODE')}"
      Rails.cache.fetch(cache_key, expires_in: CACHE_TTL, race_condition_ttl: 10.seconds, skip_nil: true) { compute }
    end

    # Persist yesterday's end-of-day state; safe to run more than once.
    def snapshot!(date = Date.yesterday)
      snapshot_historical!(date)
    end

    # Rebuild one historical day from `cell_outputs`.
    def snapshot_historical!(date)
      circulating = historical_circulating_supply(date)
      cutoff_ms = date.next_day.beginning_of_day.to_i * 1000
      capacity, dao_capacity, live_cells, addresses = historical_totals(cutoff_ms)
      save_snapshot!(
        date,
        sphincs_capacity: capacity,
        sphincs_dao_capacity: dao_capacity,
        sphincs_live_cells_count: live_cells,
        sphincs_addresses_count: addresses,
        circulating_supply: circulating,
      )
    end

    def compute
      ApplicationRecord.transaction(isolation: :repeatable_read) do
        block_number = Block.recent.pick(:number)
        next if block_number.nil?

        capacity, dao_capacity, live_cells, addresses = totals(CellOutput.live)
        circulating = circulating_supply(block_number)

        {
          sphincs_capacity: capacity,
          sphincs_dao_capacity: dao_capacity,
          sphincs_live_cells_count: live_cells,
          sphincs_addresses_count: addresses,
          circulating_supply: circulating,
          circulation_ratio: QuantumStatistic.ratio(capacity, circulating),
          block_number: block_number,
          updated_at: Time.current,
        }
      end
    end

    private

    def save_snapshot!(date, numbers)
      # Backfill, daily jobs and reorgs may refresh the same day concurrently.
      QuantumStatistic.upsert(numbers.merge(stat_date: date), unique_by: :stat_date)
      QuantumStatistic.find_by!(stat_date: date)
    end

    def historical_totals(cutoff_ms)
      cells = CellOutput.where(status: %i[live dead]).
        where("block_timestamp < ?", cutoff_ms).
        where("status = ? OR consumed_block_timestamp >= ?", CellOutput.statuses[:live], cutoff_ms)
      totals(cells)
    end

    # The periodic address summaries can lag block import. Count all four
    # metrics from the same set of cells, including both DAO phases.
    def totals(cells)
      scripts = LockScript.where(self.class.deployment).where("length(args) = 66")
      dao_types = CellOutput.cell_types.values_at(:nervos_dao_deposit, :nervos_dao_withdrawing)
      cells.where(lock_script_id: scripts.select(:id)).pick(
        Arel.sql("SUM(capacity)"),
        Arel.sql("SUM(capacity) FILTER (WHERE cell_type IN (#{dao_types.join(', ')}))"),
        Arel.sql("COUNT(*)"),
        Arel.sql("COUNT(DISTINCT address_id) FILTER (WHERE capacity > 0)"),
      ).map(&:to_i)
    end

    def circulating_supply(tip_number)
      MarketData.new(indicator: "circulating_supply", tip_block_number: tip_number, unit: "shannon").call.to_i
    end

    def historical_circulating_supply(date)
      stat = DailyStatistic.find_by(created_at_unixtimestamp: date.beginning_of_day.to_i)
      raise MissingSupply, "daily statistic missing for #{date}" unless stat&.circulating_supply

      stat.circulating_supply.to_i
    end
  end
end
