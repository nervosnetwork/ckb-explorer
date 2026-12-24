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
      SnapshotWorker.expects(:perform_async).with(Date.yesterday.iso8601).once

      capture_io { load Rails.root.join("lib/scheduler.rb"), true }
    end

    test "daily enqueue repairs missing days once their supply becomes available" do
      date = Date.yesterday
      [date - 2, date - 1, date].each do |d|
        create(:daily_statistic, created_at_unixtimestamp: d.beginning_of_day.to_i, circulating_supply: 10_000)
      end
      QuantumStatistic.create!(stat_date: date - 2)
      SnapshotWorker.expects(:perform_async).with((date - 2).iso8601).never
      SnapshotWorker.expects(:perform_async).with((date - 1).iso8601).once
      SnapshotWorker.expects(:perform_async).with(date.iso8601).once
      SnapshotWorker.schedule
    end

    test "reorg refreshes affected completed snapshots after daily statistics" do
      day = Date.yesterday
      time = day.beginning_of_day
      create(:daily_statistic, created_at_unixtimestamp: time.to_i, block_timestamp: time.end_of_day.to_i * 1000)
      QuantumStatistic.create!(stat_date: day)
      ForkedEvent.create!(epoch_number: 1, block_timestamp: time.noon.to_i * 1000)
      Charts::EpochStatisticGenerator.any_instance.stubs(:call)
      Charts::DailyStatisticGenerator.any_instance.expects(:call)
      SnapshotWorker.expects(:perform_async).with(day.iso8601).once
      Charts::ForkedEventProcessor.new.perform
    end

    test "testnet snapshots the previous day" do
      ENV["CKB_NET_MODE"] = "testnet"
      Collector.any_instance.expects(:snapshot!).with(Date.yesterday)

      @worker.perform
    end
  end
end
