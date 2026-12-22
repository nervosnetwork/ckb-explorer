module QuantumStats
  # Runs once a day (see lib/scheduler.rb) and stores the adoption snapshot.
  class SnapshotWorker
    include Sidekiq::Worker
    sidekiq_options queue: "critical", retry: 3

    def perform(date = nil)
      return unless ENV["CKB_NET_MODE"] == "mainnet"

      QuantumStats::Collector.new.snapshot!(date ? Date.parse(date.to_s) : Date.yesterday)
    end
  end
end
