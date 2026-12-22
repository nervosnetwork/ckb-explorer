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

      test "statistics are available only on mainnet" do
        ENV["CKB_NET_MODE"] = "testnet"

        get "/api/v2/quantum_stats"

        assert_response :not_found
      end
    end
  end
end
