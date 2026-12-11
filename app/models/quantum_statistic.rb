# Daily snapshot of how much circulating CKB sits behind a quantum-resistant
# (SPHINCS+) lock script. One row per day, written by QuantumStats::SnapshotWorker.
class QuantumStatistic < ApplicationRecord
  validates :stat_date, presence: true, uniqueness: true

  # Share of the circulating supply that is quantum-resistant, as a fraction (0..1).
  def circulation_ratio
    return BigDecimal(0) if circulating_supply.to_d.zero?

    sphincs_capacity.to_d / circulating_supply.to_d
  end
end
