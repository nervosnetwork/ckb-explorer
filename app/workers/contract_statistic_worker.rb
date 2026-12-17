class ContractStatisticWorker
  include Sidekiq::Worker
  sidekiq_options queue: "critical"

  def perform
    h24_start_block_number = Block.where("timestamp >= ?", 24.hours.ago.to_i * 1000).minimum(:number)
    ActiveRecord::Base.connection.execute("SET statement_timeout = 0")

    Contract.live_verified.find_each do |contract|
      contract_cell_ids = CellDepsOutPoint.list_contract_cell_ids_by_contract([contract.id])
      ckb_transactions_count, h24_ckb_transactions_count =
        compute_tx_counts(contract_cell_ids, h24_start_block_number)
      referring_cells_count, total_referring_cells_capacity, addresses_count =
        compute_referring_cell_stats(contract)

      contract.update(
        ckb_transactions_count:,
        h24_ckb_transactions_count:,
        referring_cells_count:,
        total_referring_cells_capacity:,
        addresses_count:,
      )
    end
  ensure
    ActiveRecord::Base.connection.execute("RESET statement_timeout")
  end

  private

  def compute_tx_counts(contract_cell_ids, h24_start_block_number)
    return [0, 0] if contract_cell_ids.blank?

    scope = CellDependency.where(contract_cell_id: contract_cell_ids)
    if h24_start_block_number
      start_block = Integer(h24_start_block_number)
      row = scope.pick(
        Arel.sql("COUNT(DISTINCT ckb_transaction_id)"),
        Arel.sql("COUNT(DISTINCT ckb_transaction_id) FILTER (WHERE block_number >= #{start_block})"),
      ) || [0, 0]
      [row[0].to_i, row[1].to_i]
    else
      [scope.distinct.count(:ckb_transaction_id), 0]
    end
  end

  def compute_referring_cell_stats(contract)
    row = Contract.referring_cells_query([contract]).pick(
      Arel.sql("COUNT(*)"),
      Arel.sql("COALESCE(SUM(cell_outputs.capacity), 0)"),
      Arel.sql("COUNT(DISTINCT cell_outputs.address_id)"),
    ) || [0, 0, 0]
    [row[0].to_i, row[1].to_i, row[2].to_i]
  end
end
