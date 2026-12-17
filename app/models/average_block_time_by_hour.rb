class AverageBlockTimeByHour < ApplicationRecord
  self.table_name = "average_block_time_by_hour"
  self.primary_key = "hour"

  HOUR_IN_MILLISECONDS = 3_600_000
  LOOKBACK_HOURS = 2

  def self.refresh(full: false)
    max_hour = full ? nil : maximum(:hour)

    if max_hour.nil?
      connection.execute("SET statement_timeout = 0")
      begin
        connection.execute(<<~SQL.squish)
          INSERT INTO average_block_time_by_hour (hour, avg_block_time_per_hour)
          SELECT ("timestamp" / #{HOUR_IN_MILLISECONDS}) AS hour, avg(block_time) AS avg_block_time_per_hour
          FROM blocks
          WHERE "timestamp" IS NOT NULL
          GROUP BY ("timestamp" / #{HOUR_IN_MILLISECONDS})
          ON CONFLICT (hour) DO UPDATE
          SET avg_block_time_per_hour = EXCLUDED.avg_block_time_per_hour
        SQL
      ensure
        connection.execute("RESET statement_timeout")
      end
    else
      start_hour = [max_hour.to_i - LOOKBACK_HOURS, 0].max
      start_timestamp = start_hour * HOUR_IN_MILLISECONDS
      sql = sanitize_sql_array([
        <<~SQL.squish,
          INSERT INTO average_block_time_by_hour (hour, avg_block_time_per_hour)
          SELECT ("timestamp" / #{HOUR_IN_MILLISECONDS}) AS hour, avg(block_time) AS avg_block_time_per_hour
          FROM blocks
          WHERE "timestamp" >= ?
          GROUP BY ("timestamp" / #{HOUR_IN_MILLISECONDS})
          ON CONFLICT (hour) DO UPDATE
          SET avg_block_time_per_hour = EXCLUDED.avg_block_time_per_hour
        SQL
        start_timestamp,
      ])
      connection.execute(sql)
    end
  end
end

# == Schema Information
#
# Table name: average_block_time_by_hour
#
#  hour                    :bigint           not null
#  avg_block_time_per_hour :decimal(, )
#
# Indexes
#
#  index_average_block_time_by_hour_on_hour  (hour) UNIQUE
#
