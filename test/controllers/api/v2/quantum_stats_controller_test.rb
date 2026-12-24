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
                      **QuantumStats::Collector.deployment,
                      args: "0x#{SecureRandom.hex(32)}")
        encoded = CkbUtils.generate_address(CKB::Types::Script.new(**lock.to_node))
        add_live_cell(lock, 800)
        assert_equal 0, lock.address.reload.balance

        get "/api/v2/quantum_stats/address/#{encoded}"

        assert_response :success
        body = response.parsed_body
        assert_equal encoded, body["address"]
        assert_equal true, body["quantum_resistant"]
        assert_equal "800", body["balance"]
        assert_equal 1, body["live_cells_count"]
      end

      test "lookup uses only live cells, and dao_deposit only counts deposits" do
        lock = create(:lock_script)
        add_live_cell(lock, 300, "nervos_dao_deposit")
        add_live_cell(lock, 400, "nervos_dao_withdrawing")
        lock.address.update!(balance: 100, live_cells_count: 1)
        url = "/api/v2/quantum_stats/address/#{CkbUtils.generate_address(CKB::Types::Script.new(**lock.to_node))}"
        get url
        assert_equal ["700", 2, "300"], response.parsed_body.values_at("balance", "live_cells_count", "dao_deposit")
        spender = create(:ckb_transaction, block: create(:block, :with_block_hash))
        CellOutput.where(lock_script_id: lock.id).each { |cell| cell.update!(status: :dead, consumed_by: spender) }
        get url
        assert_equal ["0", 0, "0"], response.parsed_body.values_at("balance", "live_cells_count", "dao_deposit")
      end

      test "address checks the entire input and rejects oversized addresses" do
        address = CkbUtils.generate_address(CKB::Types::Script.new(**create(:lock_script).to_node))
        get "/api/v2/quantum_stats/address/#{address}.json"
        assert_response :unprocessable_entity
        CkbUtils.expects(:parse_address).never
        get "/api/v2/quantum_stats/address/ckb1#{'q' * 1020}"
        assert_response :unprocessable_entity
      end

      test "history cache reflects backfilled days" do
        get "/api/v2/quantum_stats/history", params: { range: "30d" }
        assert_empty response.parsed_body
        QuantumStatistic.create!(stat_date: Date.yesterday, sphincs_capacity: 10, circulating_supply: 100)
        get "/api/v2/quantum_stats/history", params: { range: "30d" }
        assert_equal ["10"], response.parsed_body.pluck("sphincs_capacity")
      end

      test "invalid ranges do not return full history" do
        ["7d", ["30d"]].each do |range|
          get "/api/v2/quantum_stats/history", params: { range: range }
          assert_response :unprocessable_entity
        end
      end

      test "no indexed block returns a temporary unavailable response" do
        QuantumStats::Collector.any_instance.stubs(:current).returns(nil)
        get "/api/v2/quantum_stats"
        assert_response :service_unavailable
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
        assert_equal "mainnet", response.parsed_body["network"]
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
        script = CKB::Types::Script.new(**QuantumStats::Collector.deployment,
                                       args: "0x#{SecureRandom.hex(20)}")

        get "/api/v2/quantum_stats/address/#{CkbUtils.generate_address(script)}"

        assert_response :success
        assert_equal false, response.parsed_body["quantum_resistant"]
        assert_equal "0", response.parsed_body["balance"]
        assert_equal 0, response.parsed_body["live_cells_count"]
      end

      test "testnet serves current statistics and history" do
        ENV["CKB_NET_MODE"] = "testnet"
        QuantumStats::Collector.any_instance.stubs(:current).returns(
          block_number: 123, updated_at: Time.current, circulation_ratio: BigDecimal("0.25"),
          sphincs_capacity: 25, circulating_supply: 100,
        )
        QuantumStatistic.create!(stat_date: Date.yesterday, sphincs_capacity: 25, circulating_supply: 100)

        get "/api/v2/quantum_stats"
        assert_response :success
        assert_equal "25", response.parsed_body["sphincs_capacity"]
        assert_equal "testnet", response.parsed_body["network"]

        get "/api/v2/quantum_stats/history"
        assert_response :success
        assert_equal [Date.yesterday.iso8601], response.parsed_body.pluck("stat_date")
      end

      test "testnet identifies funded data2 locks and rejects addresses from another network" do
        ENV["CKB_NET_MODE"] = "testnet"
        lock = create(:lock_script,
                      code_hash: "0x147ecbb5c5127d982ee1362d2c2bb4267803da2eb006d150e88af6caaa0a7eaf",
                      hash_type: "data2", args: "0x#{SecureRandom.hex(32)}")
        add_live_cell(lock, 500)
        script = CKB::Types::Script.new(**lock.to_node)
        encoded = CkbUtils.generate_address(script)

        get "/api/v2/quantum_stats/address/#{encoded}"
        assert_response :success
        assert_equal true, response.parsed_body["quantum_resistant"]
        assert_equal "500", response.parsed_body["balance"]

        ENV["CKB_NET_MODE"] = "mainnet"
        get "/api/v2/quantum_stats/address/#{encoded}"
        assert_response :unprocessable_entity

        mainnet_address = CkbUtils.generate_address(script)
        get "/api/v2/quantum_stats/address/#{mainnet_address}"
        assert_response :success
        assert_equal false, response.parsed_body["quantum_resistant"]

        ENV["CKB_NET_MODE"] = "testnet"
        get "/api/v2/quantum_stats/address/#{mainnet_address}"
        assert_response :unprocessable_entity
      end

      private

      def add_live_cell(lock, capacity, cell_type = "normal")
        block = create(:block, :with_block_hash)
        # Bypass the factory's after-create balance update, like block import.
        build(:cell_output, address: lock.address, lock_script: lock, block: block,
                            ckb_transaction: create(:ckb_transaction, block: block), capacity: capacity, cell_type: cell_type).save!
      end
    end
  end
end
