# Daily snapshot of how much circulating CKB sits behind a quantum-resistant
# (SPHINCS+) lock script. One row per day, written by QuantumStats::SnapshotWorker.
class QuantumStatistic < ApplicationRecord
  validates :stat_date, presence: true, uniqueness: true

  # Share of the circulating supply that is quantum-resistant, as a fraction (0..1).
  def self.ratio(capacity, supply)
    return BigDecimal("0") unless supply.to_d.positive?

    (capacity.to_d / supply.to_d).round(12)
  end

  def circulation_ratio
    self.class.ratio(sphincs_capacity, circulating_supply)
  end
end
