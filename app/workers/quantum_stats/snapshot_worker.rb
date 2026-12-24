module QuantumStats
  # Runs once a day (see lib/scheduler.rb) and stores the adoption snapshot.
  class SnapshotWorker
    include Sidekiq::Worker
    sidekiq_options queue: "default", retry: 3

    # Pin each job to its UTC+8 date, even when a retry crosses midnight.
    # Check at least the default chart window on a fresh deployment.
    def self.schedule
      target = Date.yesterday
      first = [QuantumStatistic.minimum(:stat_date), target - 29].compact.min
      existing = QuantumStatistic.where(stat_date: first...target).pluck(:stat_date)
      window = first.beginning_of_day.to_i...target.beginning_of_day.to_i
      available = DailyStatistic.where(created_at_unixtimestamp: window).
        where.not(circulating_supply: nil).pluck(:created_at_unixtimestamp)
      missing = available.map { |timestamp| Time.zone.at(timestamp).to_date } - existing
      perform_async(target.iso8601)
      missing.each { |date| perform_async(date.iso8601) }
    end

    def perform(date = nil)
      QuantumStats::Collector.new.snapshot!(date ? Date.parse(date.to_s) : Date.yesterday)
    end
  end
end
