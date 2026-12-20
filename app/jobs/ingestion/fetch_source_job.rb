module Ingestion
  class FetchSourceJob < ApplicationJob
    class TransientError < StandardError; end

    SOURCES = {
      "openrouter" => Ingestion::Sources::Openrouter,
      "artificial_analysis" => Ingestion::Sources::ArtificialAnalysis
    }.freeze

    RETRYABLE_HTTP_STATUSES = [ 429, *(500..599) ].freeze

    queue_as :ingestion

    retry_on TransientError, wait: :polynomially_longer, attempts: 4

    def perform(source_name)
      source_class = SOURCES.fetch(source_name.to_s) do
        raise ArgumentError, "Unknown ingestion source: #{source_name.inspect}"
      end

      result = Ingestion::RawIngestor.call(source: source_class.new)

      case result.status
      when :succeeded
        Rails.logger.info(
          "[Ingestion::FetchSourceJob] source=#{source_name} status=succeeded " \
          "run_id=#{result.source_run.id} http=#{result.raw_payload.http_status}"
        )
        Pipeline::SyncJob.perform_later
      when :skipped
        Rails.logger.info(
          "[Ingestion::FetchSourceJob] source=#{source_name} status=skipped reason=lock_held"
        )
      when :failed
        handle_failure(source_name, result)
      end

      result
    end

    private

    def handle_failure(source_name, result)
      run = result.source_run
      message = "[Ingestion::FetchSourceJob] source=#{source_name} status=failed " \
        "run_id=#{run&.id} error_class=#{run&.error_class} error=#{run&.error_message}"

      if transient_failure?(result)
        Rails.logger.warn("#{message} action=retry")
        raise TransientError, message
      else
        Rails.logger.error("#{message} action=stop")
      end
    end

    def transient_failure?(result)
      return true if result.error.is_a?(Faraday::Error)

      RETRYABLE_HTTP_STATUSES.include?(result.raw_payload&.http_status)
    end
  end
end
