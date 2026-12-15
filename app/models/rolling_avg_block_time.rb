# This is a materialized view backed by the average_block_time_by_hour table.
class RollingAvgBlockTime < ApplicationRecord
  self.table_name = "rolling_avg_block_time"
  default_scope { order(timestamp: :asc) }

  def self.refresh
    populated = connection.select_value(<<~SQL.squish)
      SELECT ispopulated
      FROM pg_matviews
      WHERE schemaname = current_schema()
        AND matviewname = 'rolling_avg_block_time'
    SQL

    if populated
      connection.execute("REFRESH MATERIALIZED VIEW CONCURRENTLY rolling_avg_block_time")
    else
      connection.execute("REFRESH MATERIALIZED VIEW rolling_avg_block_time")
    end
  end
end

# == Schema Information
#
# Table name: rolling_avg_block_time
#
#  timestamp             :bigint
#  avg_block_time_daily  :decimal(, )
#  avg_block_time_weekly :decimal(, )
#
# Indexes
#
#  index_rolling_avg_block_time_on_timestamp  (timestamp) UNIQUE
#
