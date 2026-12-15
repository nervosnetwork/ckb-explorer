class ReplaceAverageBlockTimeByHourWithTable < ActiveRecord::Migration[7.0]
  def up
    execute <<~SQL.squish
      CREATE TABLE average_block_time_by_hour_new (
        hour bigint NOT NULL,
        avg_block_time_per_hour numeric
      )
    SQL

    execute <<~SQL
      DO $$
      BEGIN
        IF EXISTS (
          SELECT 1 FROM pg_matviews
          WHERE schemaname = current_schema()
            AND matviewname = 'average_block_time_by_hour'
            AND ispopulated
        ) THEN
          INSERT INTO average_block_time_by_hour_new (hour, avg_block_time_per_hour)
          SELECT hour, avg_block_time_per_hour FROM average_block_time_by_hour;
        END IF;
      END $$;
    SQL

    execute "DROP MATERIALIZED VIEW IF EXISTS rolling_avg_block_time"
    execute "DROP MATERIALIZED VIEW IF EXISTS average_block_time_by_hour"
    execute "ALTER TABLE average_block_time_by_hour_new RENAME TO average_block_time_by_hour"
    execute "CREATE UNIQUE INDEX index_average_block_time_by_hour_on_hour ON average_block_time_by_hour USING btree (hour)"

    execute <<~SQL
      CREATE MATERIALIZED VIEW rolling_avg_block_time AS
       SELECT (hour * 3600) AS "timestamp",
          avg(avg_block_time_per_hour) OVER (ORDER BY hour ROWS BETWEEN 24 PRECEDING AND CURRENT ROW) AS avg_block_time_daily,
          avg(avg_block_time_per_hour) OVER (ORDER BY hour ROWS BETWEEN (7 * 24) PRECEDING AND CURRENT ROW) AS avg_block_time_weekly
         FROM average_block_time_by_hour
        WITH NO DATA;
    SQL
    execute 'CREATE UNIQUE INDEX index_rolling_avg_block_time_on_timestamp ON rolling_avg_block_time USING btree ("timestamp")'

    execute <<~SQL
      DO $$
      BEGIN
        IF EXISTS (SELECT 1 FROM average_block_time_by_hour LIMIT 1) THEN
          REFRESH MATERIALIZED VIEW rolling_avg_block_time;
        END IF;
      END $$;
    SQL
  end

  def down
    execute "DROP MATERIALIZED VIEW IF EXISTS rolling_avg_block_time"
    execute "DROP TABLE IF EXISTS average_block_time_by_hour"

    execute <<~SQL
      CREATE MATERIALIZED VIEW average_block_time_by_hour AS
       SELECT ("timestamp" / 3600000) AS hour,
          avg(block_time) AS avg_block_time_per_hour
         FROM blocks
        GROUP BY ("timestamp" / 3600000)
        WITH NO DATA;
    SQL
    execute "CREATE UNIQUE INDEX index_average_block_time_by_hour_on_hour ON average_block_time_by_hour USING btree (hour)"

    execute <<~SQL
      CREATE MATERIALIZED VIEW rolling_avg_block_time AS
       SELECT (hour * 3600) AS "timestamp",
          avg(avg_block_time_per_hour) OVER (ORDER BY hour ROWS BETWEEN 24 PRECEDING AND CURRENT ROW) AS avg_block_time_daily,
          avg(avg_block_time_per_hour) OVER (ORDER BY hour ROWS BETWEEN (7 * 24) PRECEDING AND CURRENT ROW) AS avg_block_time_weekly
         FROM average_block_time_by_hour
        WITH NO DATA;
    SQL
    execute 'CREATE UNIQUE INDEX index_rolling_avg_block_time_on_timestamp ON rolling_avg_block_time USING btree ("timestamp")'
  end
end
