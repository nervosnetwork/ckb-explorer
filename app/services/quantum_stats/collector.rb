module QuantumStats
  # Reads the current on-chain picture for the quantum-resistant lock script.
  #
  # The explorer keeps one row per address with its aggregated balance, live cell
  # count and DAO deposit, so the current numbers are cheap aggregates over
  # `addresses`. Historical days (used by the backfill task) instead reconstruct
  # "live at end of day" from `cell_outputs`.
  class Collector
    # SPHINCS+ mainnet lock deployment (nervosnetwork/quantum-resistant-lock-script,
    # see deployment/mainnet/info.json).
    SPHINCS_CODE_HASH = "0x36c971b8d41fbd94aabca77dc75e826729ac98447b46f91e00796155dddb0d29".freeze
    SPHINCS_HASH_TYPE = "data1".freeze

    CACHE_KEY = "quantum_stats/current".freeze
    CACHE_TTL = 10.minutes

    def current
      Rails.cache.fetch(CACHE_KEY, expires_in: CACHE_TTL) { compute }
    end

    # Persist today's numbers; safe to run more than once per day.
    def snapshot!(date = Date.yesterday)
      save_snapshot!(date, compute)
    end

    # Rebuild one historical day from `cell_outputs`.
    def snapshot_historical!(date, end_of_day_ms)
      capacity, dao_capacity, live_cells, addresses = historical_totals(end_of_day_ms)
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
      capacity, dao_capacity, live_cells, addresses = totals
      circulating = circulating_supply

      {
        sphincs_capacity: capacity,
        sphincs_dao_capacity: dao_capacity,
        sphincs_live_cells_count: live_cells,
        sphincs_addresses_count: addresses,
        circulating_supply: circulating,
        circulation_ratio: ratio(capacity, circulating),
        updated_at: Time.current,
      }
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

    def code_hash_bin
      @code_hash_bin ||= [SPHINCS_CODE_HASH.delete_prefix("0x")].pack("H*")
    end

    def sphincs_lock_scripts
      LockScript.where(code_hash: code_hash_bin, hash_type: SPHINCS_HASH_TYPE)
    end

    def totals
      row = Address.where(lock_script_id: sphincs_lock_scripts.select(:id)).pick(
        Arel.sql("COALESCE(SUM(balance), 0)"),
        Arel.sql("COALESCE(SUM(dao_deposit), 0)"),
        Arel.sql("COALESCE(SUM(live_cells_count), 0)"),
        Arel.sql("COUNT(*)"),
      )
      to_ints(row)
    end

    def historical_totals(end_of_day_ms)
      # `cell_outputs.lock_script_id` is indexed, and a cell counts when it existed
      # at the end of the day and had not been spent yet.
      row = CellOutput.
        joins("INNER JOIN lock_scripts ls ON ls.id = cell_outputs.lock_script_id").
        where("ls.code_hash = ?", code_hash_bin).
        where("cell_outputs.block_timestamp <= ?", end_of_day_ms).
        where("cell_outputs.status = ? OR cell_outputs.consumed_block_timestamp > ?",
              CellOutput.statuses[:live], end_of_day_ms).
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

    def circulating_supply
      DailyStatistic.order(created_at_unixtimestamp: :desc).limit(1).pick(:circulating_supply).to_d.to_i
    end

    def historical_circulating_supply(date)
      DailyStatistic.
        where("created_at_unixtimestamp <= ?", date.end_of_day.to_i).
        order(:created_at_unixtimestamp).
        last&.circulating_supply.to_d.to_i
    end

    def ratio(capacity, circulating)
      return BigDecimal(0) if circulating.to_d.zero?

      (capacity.to_d / circulating.to_d).round(8)
    end
  end
end
