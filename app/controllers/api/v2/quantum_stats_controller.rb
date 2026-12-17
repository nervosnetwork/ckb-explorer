module Api
  module V2
    # Adoption of the quantum-resistant (SPHINCS+) lock script on mainnet.
    #
    # * GET /api/v2/quantum_stats                 current numbers
    # * GET /api/v2/quantum_stats/history?range=  daily snapshots (30d / 90d / all)
    # * GET /api/v2/quantum_stats/address/:addr   which lock an address uses
    class QuantumStatsController < BaseController
      RANGES = { "30d" => 30, "90d" => 90 }.freeze

      def show
        render json: serialize_current(QuantumStats::Collector.new.current)
      end

      def history
        days = RANGES[params[:range]]
        scope = QuantumStatistic.order(:stat_date)
        scope = scope.where(stat_date: days.days.ago.to_date..) if days

        render json: scope.map { |row| serialize_history(row) }
      end

      def address
        parsed = CkbUtils.parse_address(params[:address])
        lock = parsed.script
        record = Address.find_by(address_hash: lock.compute_hash)

        render json: {
          address: parsed.address,
          code_hash: lock.code_hash,
          hash_type: lock.hash_type,
          args: lock.args,
          quantum_resistant: QuantumStats::Collector::SPHINCS_CODE_HASH.casecmp?(lock.code_hash) &&
            lock.hash_type == QuantumStats::Collector::SPHINCS_HASH_TYPE,
          balance: record&.balance.to_s,
          live_cells_count: record&.live_cells_count.to_i,
          dao_deposit: record&.dao_deposit.to_s,
        }
      rescue StandardError
        render json: { error: "invalid address" }, status: :unprocessable_entity
      end

      private

      def serialize_current(stats)
        {
          sphincs_capacity: stats[:sphincs_capacity].to_s,
          sphincs_dao_capacity: stats[:sphincs_dao_capacity].to_s,
          sphincs_live_cells_count: stats[:sphincs_live_cells_count],
          sphincs_addresses_count: stats[:sphincs_addresses_count],
          circulating_supply: stats[:circulating_supply].to_s,
          circulation_ratio: stats[:circulation_ratio].to_s("F"),
          updated_at: stats[:updated_at].iso8601,
        }
      end

      def serialize_history(row)
        {
          stat_date: row.stat_date,
          sphincs_capacity: row.sphincs_capacity.to_s,
          sphincs_dao_capacity: row.sphincs_dao_capacity.to_s,
          sphincs_addresses_count: row.sphincs_addresses_count,
          sphincs_live_cells_count: row.sphincs_live_cells_count,
          circulating_supply: row.circulating_supply.to_s,
          circulation_ratio: row.circulation_ratio.to_s("F"),
        }
      end
    end
  end
end
