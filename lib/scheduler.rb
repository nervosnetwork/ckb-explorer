root = __dir__
root = File.dirname(root) until File.exist?(File.join(root, "config"))
Dir.chdir(root)
ENV["BUNDLE_GEMFILE"] ||= File.expand_path("../Gemfile", __dir__)
require "rubygems"
require "bundler/setup"

ENV["RAILS_ENV"] ||= "development"
require File.join(root, "config", "environment")

require "rufus-scheduler"
s = Rufus::Scheduler.singleton

def s.around_trigger(job, &block)
  t = Time.now
  puts "Starting job #{job.id} at #{Time.now}"
  Rails.application.executor.wrap do
    ActiveRecord::Base.connection_pool.with_connection do
      ActiveRecord::Base.cache(&block)
    end
  end
  puts "job #{job.id} finished in #{Time.now - t} seconds."
end

def call_worker(clz)
  clz = clz.constantize if clz.is_a?(String)

  puts "invoking #{clz.name}"
  clz.perform_async
  puts "fininsh #{clz.name}"
end

s.cron "0 8 * * *" do
  call_worker Charts::DailyStatistic
  call_worker GenerateUdtHourlyStatisticWorker
  call_worker GenerateRgbppAssetsStatisticWorker
end

s.cron "20 0 * * *" do
  call_worker QuantumStats::SnapshotWorker
end

s.every "10m", overlap: false do
  call_worker Charts::BlockStatistic
end

s.every "30m", overlap: false do
  call_worker Charts::EpochStatistic
end

s.every "1h", overlap: false do
  call_worker DaoContractUnclaimedCompensationGenerator
end

s.cron "0 */6 * * *" do
  call_worker AddressAverageDepositTimeGenerator
end

s.every "1h", overlap: false do
  call_worker AverageBlockTimeGenerator
end

s.every "1h", overlap: false do
  call_worker AddressUnclaimedCompensationGenerator
end

# s.every "2m", overlap: false do
#   call_worker PoolTransactionCheckWorker
# end

s.interval "10m", overlap: false do
  StatisticInfo.default.reset! :transactions_count_per_minute
end

s.interval "1h", overlap: false do
  StatisticInfo.default.reset! :average_block_time
end

s.interval "1h", overlap: false do
  StatisticInfo.default.reset! :transaction_fee_rates
end

# s.interval "30s", overlap: false do
#   puts "reset pending_transaction_fee_rates"
#   StatisticInfo.default.reset! :pending_transaction_fee_rates
# end

s.interval "1h" do
  puts "reset transactions_last_24hrs"
  StatisticInfo.default.reset! :transactions_last_24hrs
end

s.every "1h", overlap: false do
  puts "reset hash_rate"
  StatisticInfo.default.reset! :hash_rate, :blockchain_info
end

s.every "4h", overlap: false do
  puts "reset address_balance_ranking, miner_ranking, last_n_days_transaction_fee_rates"
  StatisticInfo.default.reset! :address_balance_ranking, :miner_ranking,
                               :last_n_days_transaction_fee_rates
end

s.every "1h", overlap: false do
  puts "update udt h24 transaction count"
  call_worker UpdateH24CkbTransactionsCountOnUdtsWorker
end

s.every "1h", overlap: false do
  puts "update token collection h24 transaction count"
  call_worker UpdateH24CkbTransactionsCountOnCollectionsWorker
end

s.cron "30 0 * * *" do
  call_worker Charts::ForkedEventProcessor
end

s.every "6h", overlap: false do
  call_worker ContractStatisticWorker
end

s.every "10h", overlap: false do
  call_worker CalculateAddressInfoWorker
end

s.cron "0,30 * * * *" do
  BitcoinStatistic.refresh
end

s.every "1h", overlap: false do
  call_worker XudtTagWorker
end

s.every "1h", overlap: false do
  call_worker TokenCollectionTagWorker
  call_worker UpdateFiberChannelWorker
end

s.every "10m", overlap: false do
  call_worker GenerateUdtHolderAllocationWorker
end

s.every "10m", overlap: false do
  call_worker AnalyzeContractFromCellDependencyWorker
end

s.cron "0 */4 * * *", overlap: false do
  call_worker FiberGraphDetectWorker
end

s.every "2h", overlap: false do
  call_worker BitcoinVoutSpentCheckerWorker
end

s.every "1h", overlap: false do
  call_worker CleanRejectedTxWorker
end

s.join
