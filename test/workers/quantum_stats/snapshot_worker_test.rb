require "test_helper"
require "rufus-scheduler"

module QuantumStats
  class SnapshotWorkerTest < ActiveSupport::TestCase
    setup do
      @previous_net_mode = ENV["CKB_NET_MODE"]
      @worker = SnapshotWorker.new
    end

    teardown do
      ENV["CKB_NET_MODE"] = @previous_net_mode
    end

    test "the daily job snapshots yesterday and can retry a specific date without duplicates" do
      ENV["CKB_NET_MODE"] = "mainnet"
      travel_to Time.zone.local(2026, 12, 24, 1) do
        date = Date.yesterday
        create(:daily_statistic, created_at_unixtimestamp: date.beginning_of_day.to_i, circulating_supply: 10_000)

        @worker.perform
        assert_equal [date], QuantumStatistic.pluck(:stat_date)
        assert_equal 10_000, QuantumStatistic.first.circulating_supply

        travel 1.day
        @worker.perform(date.iso8601)
        assert_equal [date], QuantumStatistic.pluck(:stat_date)
      end
    end

    test "the scheduler enqueues the snapshot daily at 09:00" do
      scheduler = stub(cron: nil, every: nil, interval: nil, join: nil)
      Rufus::Scheduler.stubs(:singleton).returns(scheduler)
      scheduler.expects(:cron).with("0 9 * * *").yields
      SnapshotWorker.expects(:perform_async).once

      capture_io { load Rails.root.join("lib/scheduler.rb"), true }
    end

    test "testnet snapshots the previous day" do
      ENV["CKB_NET_MODE"] = "testnet"
      Collector.any_instance.expects(:snapshot!).with(Date.yesterday)

      @worker.perform
    end
  end
end
