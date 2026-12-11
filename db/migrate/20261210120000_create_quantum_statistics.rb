class CreateQuantumStatistics < ActiveRecord::Migration[7.0]
  def change
    create_table :quantum_statistics do |t|
      t.date :stat_date, null: false
      # Capacity is stored in shannons, like every other capacity column in this schema.
      t.decimal :sphincs_capacity, precision: 30, scale: 0, default: 0, null: false
      t.decimal :sphincs_dao_capacity, precision: 30, scale: 0, default: 0, null: false
      t.decimal :circulating_supply, precision: 30, scale: 0, default: 0, null: false
      t.bigint :sphincs_addresses_count, default: 0, null: false
      t.bigint :sphincs_live_cells_count, default: 0, null: false
      t.timestamps
    end

    add_index :quantum_statistics, :stat_date, unique: true
  end
end
