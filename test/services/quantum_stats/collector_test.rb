require "test_helper"
require "minitest/mock"

module QuantumStats
  class CollectorTest < ActiveSupport::TestCase
    setup do
      @previous_net_mode = ENV["CKB_NET_MODE"]
      ENV["CKB_NET_MODE"] = "mainnet"
      @date = Date.new(2026, 12, 20)
      @cutoff_ms = @date.next_day.beginning_of_day.to_i * 1000
      @collector = Collector.new
      @block = create(:block, :with_block_hash)
      @tx = create(:ckb_transaction, block: @block)
      @spender = create(:ckb_transaction, block: @block)
      @lock = create(:lock_script,
                     **Collector.deployment,
                     args: "0x#{SecureRandom.hex(32)}")
    end

    teardown do
      ENV["CKB_NET_MODE"] = @previous_net_mode
    end

    test "current totals count funded SPHINCS+ addresses and both DAO cell states" do
      create_cell(@lock, capacity: 800, cell_type: "nervos_dao_deposit")
      create_cell(@lock, capacity: 900, cell_type: "nervos_dao_withdrawing")
      # The block processor writes cells before the periodic address summaries.
      @lock.address.update!(balance: 0, live_cells_count: 0)
      spent = create(:lock_script, **Collector.deployment, args: "0x#{SecureRandom.hex(32)}")
      create_cell(spent, capacity: 100, status: "dead", consumed_by: @spender)
      spent.address.update!(balance: 100, live_cells_count: 1)
      other = create(:lock_script, code_hash: "0x36c971b8d41fbd94aabca77dc75e826729ac98447b46f91e00796155dddb0d29",
                                  hash_type: "data1", args: "0x#{SecureRandom.hex(32)}")
      create_cell(other, capacity: 1_000)
      create(:lock_script, **Collector.deployment, args: "0x#{SecureRandom.hex(32)}")

      MarketData.expects(:new).with(indicator: "circulating_supply", tip_block_number: @block.number,
                                    unit: "shannon").returns(stub(call: 10_000))

      with_snapshot_transaction do
        stats = @collector.current
        assert_equal 1_700, stats[:sphincs_capacity]
        assert_equal 1_700, stats[:sphincs_dao_capacity]
        assert_equal 2, stats[:sphincs_live_cells_count]
        assert_equal 1, stats[:sphincs_addresses_count]
        assert_equal @block.number, stats[:block_number]
        assert_equal BigDecimal("0.17"), stats[:circulation_ratio]
        assert_equal stats, @collector.current
      end
    end

    test "current and historical statistics select only the network's deployment" do
      create_cell(@lock, capacity: 800)
      ENV["CKB_NET_MODE"] = "testnet"
      code_hash = "0x147ecbb5c5127d982ee1362d2c2bb4267803da2eb006d150e88af6caaa0a7eaf"
      test_lock = create(:lock_script, code_hash: code_hash, hash_type: "data2", args: "0x#{SecureRandom.hex(32)}")
      other = create(:lock_script, code_hash: code_hash, hash_type: "type", args: "0x#{SecureRandom.hex(32)}")
      create_cell(test_lock, capacity: 600, cell_type: "nervos_dao_deposit")
      create_cell(other, capacity: 100)
      create(:daily_statistic, created_at_unixtimestamp: @date.beginning_of_day.to_i, circulating_supply: 10_000)

      MarketData.any_instance.stubs(:call).returns(10_000)
      with_snapshot_transaction do
        ENV["CKB_NET_MODE"] = "mainnet"
        assert_equal 800, Collector.new.current[:sphincs_capacity]
        ENV["CKB_NET_MODE"] = "testnet"
        stats = Collector.new.current
        assert_equal 600, stats[:sphincs_capacity]
        assert_equal 1, stats[:sphincs_addresses_count]
        assert_equal 1, stats[:sphincs_live_cells_count]
      end

      snapshot = Collector.new.snapshot!(@date)
      assert_equal 600, snapshot.sphincs_capacity
      assert_equal 600, snapshot.sphincs_dao_capacity
      assert_equal BigDecimal("0.06"), snapshot.circulation_ratio
    end

    test "historical snapshot includes a cell spent exactly at midnight and excludes one created then" do
      create_cell(@lock, capacity: 800, cell_type: "nervos_dao_deposit",
                         status: "dead", block_timestamp: @cutoff_ms - 1,
                         consumed_block_timestamp: @cutoff_ms, consumed_by: @spender)
      create_cell(@lock, capacity: 900, block_timestamp: @cutoff_ms)
      create(:daily_statistic, created_at_unixtimestamp: @date.beginning_of_day.to_i,
                               circulating_supply: 10_000)

      snapshot = @collector.snapshot_historical!(@date)
      assert_equal 800, snapshot.sphincs_capacity.to_i
      assert_equal 800, snapshot.sphincs_dao_capacity.to_i
      assert_equal 1, snapshot.sphincs_live_cells_count
      assert_equal 1, snapshot.sphincs_addresses_count
      assert_equal 10_000, snapshot.circulating_supply.to_i
      assert_equal BigDecimal("0.08"), snapshot.circulation_ratio
    end

    test "snapshot uses historical data and refuses a missing daily supply" do
      create_cell(@lock, capacity: 800, block_timestamp: @cutoff_ms - 1)
      @collector.expects(:historical_totals).never
      assert_raises(QuantumStats::Collector::MissingSupply) { @collector.snapshot!(@date) }
      assert_equal 0, QuantumStatistic.count
    end

    test "no indexed block is not cached as a zero adoption result" do
      with_snapshot_transaction do
        Block.stubs(:recent).returns(Block.none, Block.where(id: @block.id))
        MarketData.any_instance.stubs(:call).returns(10_000)
        assert_nil @collector.current
        assert_equal @block.number, @collector.current[:block_number]
      end
    end

    test "current and historical ratios use the same precision and ignore invalid supply" do
      assert_equal BigDecimal("0.333333333333"), QuantumStatistic.new(sphincs_capacity: 1, circulating_supply: 3).circulation_ratio
      assert_equal 0, QuantumStatistic.new(sphincs_capacity: 1, circulating_supply: -1).circulation_ratio
      assert_equal 0, QuantumStatistic.new(sphincs_capacity: 1, circulating_supply: 0).circulation_ratio
    end

    private

    # DatabaseCleaner already opened a transaction, so we cannot set isolation again.
    def with_snapshot_transaction(&block)
      transaction = lambda do |isolation:, &read|
        assert_equal :repeatable_read, isolation
        read.call
      end
      ApplicationRecord.stub(:transaction, transaction, &block)
    end

    def create_cell(lock, **attrs)
      create(:cell_output,
             **{ block: @block, ckb_transaction: @tx, address: lock.address,
                 lock_script: lock, block_timestamp: @cutoff_ms - 1 }.merge(attrs))
    end
  end
end
