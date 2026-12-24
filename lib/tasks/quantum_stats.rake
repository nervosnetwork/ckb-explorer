namespace :quantum_stats do
  desc "Backfill daily quantum-resistant adoption snapshots (default: last 30 days)"
  task :backfill, [:days] => :environment do |_task, args|
    days = (args[:days] || 30).to_i
    raise ArgumentError, "days must be positive" unless days.positive?

    collector = QuantumStats::Collector.new

    today = Date.current
    (1..days).each do |offset|
      date = today - offset
      record = collector.snapshot_historical!(date)
      puts format(
        "%s  sphincs=%s CKB  ratio=%s  addresses=%d  cells=%d",
        date,
        (record.sphincs_capacity.to_d / 100_000_000).round(2),
        record.circulation_ratio.round(8).to_s("F"),
        record.sphincs_addresses_count,
        record.sphincs_live_cells_count
      )
    rescue QuantumStats::Collector::MissingSupply => e
      warn "Skipping snapshot: #{e.message}"
    end
  end
end
