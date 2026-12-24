require "test_helper"

module Api
  module V2
    class QuantumStatsControllerTest < ActionDispatch::IntegrationTest
      setup do
        @previous_net_mode = ENV["CKB_NET_MODE"]
        ENV["CKB_NET_MODE"] = "mainnet"
      end

      teardown do
        ENV["CKB_NET_MODE"] = @previous_net_mode
      end

      test "address lookup returns a nonzero balance for a funded SPHINCS+ lock" do
        lock = create(:lock_script,
                      code_hash: QuantumStats::Collector::SPHINCS_CODE_HASH,
                      hash_type: QuantumStats::Collector::SPHINCS_HASH_TYPE,
                      args: "0x#{SecureRandom.hex(32)}")
        encoded = CkbUtils.generate_address(CKB::Types::Script.new(**lock.to_node))
        address = lock.address
        address.update!(balance: 800, live_cells_count: 1)

        get "/api/v2/quantum_stats/address/#{encoded}"

        assert_response :success
        body = response.parsed_body
        assert_equal encoded, body["address"]
        assert_equal true, body["quantum_resistant"]
        assert_equal "800", body["balance"]
        assert_equal 1, body["live_cells_count"]
      end

      test "current statistics identify the indexed block" do
        QuantumStats::Collector.any_instance.stubs(:current).returns(
          block_number: 21_325_154, updated_at: Time.current,
          sphincs_capacity: 26_839_312_508_520_131, sphincs_dao_capacity: 25_078_990_813_560_330,
          sphincs_live_cells_count: 145, sphincs_addresses_count: 50,
          circulating_supply: 5_013_155_920_204_546_564, circulation_ratio: BigDecimal("0.005353775732"),
        )

        get "/api/v2/quantum_stats"

        assert_response :success
        assert_equal 21_325_154, response.parsed_body["block_number"]
        assert_equal "26839312508520131", response.parsed_body["sphincs_capacity"]
        assert_equal 145, response.parsed_body["sphincs_live_cells_count"]
      end

      test "history includes the cutoff day and orders snapshots by date" do
        travel_to Time.zone.local(2026, 12, 24, 12) do
          [1, 31, 91, 30, 90].each do |days|
            QuantumStatistic.create!(stat_date: Date.current - days, sphincs_capacity: 25, circulating_supply: 100)
          end

          { "30d" => [30, 1], "90d" => [90, 31, 30, 1], "all" => [91, 90, 31, 30, 1] }.each do |range, days|
            get "/api/v2/quantum_stats/history", params: { range: range }

            assert_response :success
            assert_equal days.map { |n| (Date.current - n).iso8601 }, response.parsed_body.pluck("stat_date")
            assert_equal "0.25", response.parsed_body.first["circulation_ratio"]
            assert_equal "25", response.parsed_body.first["sphincs_capacity"]
          end
        end
      end

      test "address lookup rejects a malformed mainnet address" do
        get "/api/v2/quantum_stats/address/ckb1invalid"

        assert_response :unprocessable_entity
        assert_equal "invalid address", response.parsed_body["error"]
      end

      test "a matching code hash with short args does not qualify as SPHINCS+" do
        script = CKB::Types::Script.new(code_hash: QuantumStats::Collector::SPHINCS_CODE_HASH,
                                       hash_type: QuantumStats::Collector::SPHINCS_HASH_TYPE,
                                       args: "0x#{SecureRandom.hex(20)}")

        get "/api/v2/quantum_stats/address/#{CkbUtils.generate_address(script)}"

        assert_response :success
        assert_equal false, response.parsed_body["quantum_resistant"]
        assert_equal "0", response.parsed_body["balance"]
        assert_equal 0, response.parsed_body["live_cells_count"]
      end

      test "statistics are available only on mainnet" do
        ENV["CKB_NET_MODE"] = "testnet"

        get "/api/v2/quantum_stats"

        assert_response :not_found
      end
    end
  end
end
