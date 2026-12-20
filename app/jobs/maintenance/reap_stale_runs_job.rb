module Maintenance
  class ReapStaleRunsJob < ApplicationJob
    queue_as :maintenance

    def perform
      reaped_count = SourceRun.reap_stale!

      if reaped_count.positive?
        Rails.logger.warn("[Maintenance::ReapStaleRunsJob] reaped_stale_runs=#{reaped_count}")
      else
        Rails.logger.info("[Maintenance::ReapStaleRunsJob] reaped_stale_runs=0")
      end

      reaped_count
    end
  end
end
