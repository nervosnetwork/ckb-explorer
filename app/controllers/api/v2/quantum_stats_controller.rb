module Api
  module V2
    # Adoption of the quantum-resistant (SPHINCS+) lock script on the indexed network.
    #
    # * GET /api/v2/quantum_stats                 current numbers
    # * GET /api/v2/quantum_stats/history?range=  daily snapshots (30d / 90d / all)
    # * GET /api/v2/quantum_stats/address/:addr   which lock an address uses
    class QuantumStatsController < BaseController
      RANGES = { "30d" => 30, "90d" => 90, "all" => nil }.freeze

      def show
        stats = QuantumStats::Collector.new.current
        return render json: { error: "waiting for indexed blocks" }, status: :service_unavailable unless stats

        render json: serialize_current(stats)
      end

      def history
        range = params.fetch(:range, "all")
        return render json: { error: "invalid range" }, status: :unprocessable_entity unless RANGES.key?(range)

        days = RANGES[range]
        scope = QuantumStatistic.order(:stat_date)
        scope = scope.where(stat_date: days.days.ago.to_date..) if days

        expires_in 5.minutes, public: true
        key = ["quantum_stats/history", ENV.fetch("CKB_NET_MODE"), range, scope.cache_key_with_version]
        rows = Rails.cache.fetch(key, expires_in: 5.minutes, race_condition_ttl: 10.seconds) do
          scope.map { |row| serialize_history(row) }
        end
        render json: rows
      end

      def address
        lock = parse_lock(params[:address])
        return render json: { error: "invalid address" }, status: :unprocessable_entity unless lock

        address_ids = Address.where(lock_hash: lock.compute_hash).select(:id)
        balance, count, deposits = CellOutput.live.where(address_id: address_ids).pick(
          Arel.sql("SUM(capacity)"),
          Arel.sql("COUNT(*)"),
          Arel.sql("SUM(capacity) FILTER (WHERE cell_type = #{CellOutput.cell_types[:nervos_dao_deposit]})"),
        )

        render json: {
          address: params[:address],
          code_hash: lock.code_hash,
          hash_type: lock.hash_type,
          args: lock.args,
          quantum_resistant: QuantumStats::Collector.sphincs_lock?(lock),
          balance: balance.to_i.to_s,
          live_cells_count: count.to_i,
          dao_deposit: deposits.to_i.to_s,
        }
      end

      private

      def parse_lock(address)
        # Match the frontend SDK's Bech32 length limit before decoding.
        return unless address.bytesize <= 1023 && address.match?(/\Ack[bt]1[a-z0-9]+\z/i)

        parsed = CkbUtils.parse_address(address)
        parsed.script if parsed.mode == ENV["CKB_NET_MODE"]
      rescue StandardError
        nil
      end

      def serialize_current(stats)
        {
          network: ENV.fetch("CKB_NET_MODE"),
          sphincs_capacity: stats[:sphincs_capacity].to_s,
          sphincs_dao_capacity: stats[:sphincs_dao_capacity].to_s,
          sphincs_live_cells_count: stats[:sphincs_live_cells_count],
          sphincs_addresses_count: stats[:sphincs_addresses_count],
          circulating_supply: stats[:circulating_supply].to_s,
          circulation_ratio: stats[:circulation_ratio].to_s("F"),
          block_number: stats[:block_number],
          updated_at: stats[:updated_at].iso8601,
        }
      end

      def serialize_history(row)
        {
          stat_date: row.stat_date,
          sphincs_capacity: row.sphincs_capacity.to_i.to_s,
          sphincs_dao_capacity: row.sphincs_dao_capacity.to_i.to_s,
          sphincs_addresses_count: row.sphincs_addresses_count,
          sphincs_live_cells_count: row.sphincs_live_cells_count,
          circulating_supply: row.circulating_supply.to_i.to_s,
          circulation_ratio: row.circulation_ratio.to_s("F"),
        }
      end
    end
  end
end
