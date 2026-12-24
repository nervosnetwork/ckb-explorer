require "test_helper"
require "rake"

class QuantumStatsTaskTest < ActiveSupport::TestCase
  setup do
    Server::Application.load_tasks if Rake::Task.tasks.empty?
    @backfill = Rake::Task["quantum_stats:backfill"]
  end

  test "backfill writes only the requested complete days, newest first" do
    travel_to Time.zone.local(2026, 12, 24, 12) do
      dates = [Date.yesterday, Date.current - 2]
      dates.each do |date|
        create(:daily_statistic, created_at_unixtimestamp: date.beginning_of_day.to_i, circulating_supply: 10_000)
      end

      output, = capture_io { @backfill.execute(days: "2") }

      assert_equal dates, QuantumStatistic.order(stat_date: :desc).pluck(:stat_date)
      assert_equal(dates.map(&:iso8601), output.lines.map { |line| line.split.first })
    end
  end

  test "missing supply is reported without discarding other days" do
    day = Date.current - 2
    create(:daily_statistic, created_at_unixtimestamp: day.beginning_of_day.to_i, circulating_supply: 10_000)
    _, errors = capture_io { @backfill.execute(days: "2") }
    assert_includes errors, Date.yesterday.iso8601
    assert_equal [day], QuantumStatistic.pluck(:stat_date)
  end

  test "backfill rejects a nonpositive day count before writing any snapshots" do
    assert_raises(ArgumentError) { @backfill.execute(days: "0") }
    assert_empty QuantumStatistic.all
  end
end
