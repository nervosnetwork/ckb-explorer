module Charts
  class ForkedEventProcessor
    include Sidekiq::Worker
    sidekiq_options queue: "critical"

    def perform
      forked_events = ForkedEvent.pending
      epoch_numbers = forked_events.pluck(:epoch_number).uniq
      epoch_numbers.each { |epoch_number| Charts::EpochStatisticGenerator.new(epoch_number).call }
      block_timestamps = forked_events.pluck(:block_timestamp).compact.uniq
      latest_daily_statistic = ::DailyStatistic.order(:created_at_unixtimestamp).last
      first_timestamp = block_timestamps.min
      if first_timestamp && latest_daily_statistic&.block_timestamp && first_timestamp < latest_daily_statistic.block_timestamp
        datetime = Time.zone.at(latest_daily_statistic.created_at_unixtimestamp)
        Charts::DailyStatisticGenerator.new(datetime).call
      end
      if first_timestamp
        first_day = Time.zone.at(first_timestamp.to_i / 1000).to_date
        QuantumStatistic.where(stat_date: first_day..Date.yesterday).pluck(:stat_date).each do |day|
          QuantumStats::SnapshotWorker.perform_async(day.iso8601)
        end
      end
      forked_events.update_all(status: "processed")
    end
  end
end
