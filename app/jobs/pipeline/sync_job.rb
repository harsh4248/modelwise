module Pipeline
  class SyncJob < ApplicationJob
    REQUIRED_SOURCES = %w[openrouter artificial_analysis].freeze

    queue_as :pipeline

    limits_concurrency to: 1, key: -> { "pipeline_sync" }, duration: 10.minutes

    retry_on ActiveRecord::Deadlocked, wait: 5.seconds, attempts: 3

    def perform
      missing = missing_sources
      if missing.any?
        Rails.logger.info(
          "[Pipeline::SyncJob] skipped reason=missing_succeeded_payloads missing=#{missing.join(',')}"
        )
        return nil
      end

      result = Pipeline::Sync.call

      Rails.logger.info(
        "[Pipeline::SyncJob] completed staged_openrouter=#{result.staged_openrouter} " \
        "staged_aa=#{result.staged_artificial_analysis} models=#{result.models_loaded} " \
        "prices_recorded=#{result.prices_recorded} tiers_closed=#{result.tiers_closed} " \
        "prices_skipped_stale=#{result.prices_skipped_stale} benchmarks=#{result.benchmarks_inserted}"
      )

      result
    end

    private

    def missing_sources
      present_sources = RawPayload.joins(:source_run)
        .where(source: REQUIRED_SOURCES, source_runs: { status: "succeeded" })
        .distinct
        .pluck(:source)

      REQUIRED_SOURCES - present_sources
    end
  end
end
