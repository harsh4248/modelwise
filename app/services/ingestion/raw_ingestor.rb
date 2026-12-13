require "uri"

module Ingestion
  class RawIngestor
    Result = Data.define(:status, :source_run, :raw_payload, :error)

    def self.call(source:, connection: nil)
      new(source: source, connection: connection).call
    end

    def initialize(source:, connection: nil)
      @source = source
      @connection = connection
    end

    def call
      source_run = start_run
      return Result.new(status: :skipped, source_run: nil, raw_payload: nil, error: nil) if source_run.nil?

      endpoint = sanitize_endpoint(@source.path)
      raw_payload = nil

      begin
        # Keep the HTTP request completely outside any database transaction.
        response = http_connection.get(@source.path)
        fetched_at = Time.current

        raw_payload = RawPayload.capture!(
          source_run: source_run,
          raw_body: response.body.to_s,
          endpoint: endpoint,
          content_type: response.headers["content-type"],
          http_status: response.status,
          fetched_at: fetched_at
        )

        if !success_status?(response.status)
          source_run.mark_failed!(
            error_class: "Ingestion::HttpError",
            error_message: "HTTP #{response.status} from #{endpoint}"
          )
          return Result.new(status: :failed, source_run: source_run, raw_payload: raw_payload, error: nil)
        end

        if raw_payload.parse_error.present?
          source_run.mark_failed!(
            error_class: "Ingestion::ParseError",
            error_message: raw_payload.parse_error
          )
          return Result.new(status: :failed, source_run: source_run, raw_payload: raw_payload, error: nil)
        end

        source_run.mark_succeeded!(rows_loaded: 1)
        Result.new(status: :succeeded, source_run: source_run, raw_payload: raw_payload, error: nil)
      rescue StandardError => e
        if source_run.running?
          source_run.mark_failed!(
            error_class: e.class.name,
            error_message: scrub_error_message(e.message)
          )
        end
        Result.new(status: :failed, source_run: source_run, raw_payload: raw_payload, error: e)
      end
    end

    private

    def start_run
      SourceRun.start!(source: @source.name)
    rescue ActiveRecord::RecordNotUnique
      nil
    end

    def http_connection
      @connection || HttpClient.build(url: @source.base_url, headers: @source.headers)
    end

    def success_status?(http_status)
      http_status.to_i.between?(200, 299)
    end

    def sanitize_endpoint(path)
      URI.parse(path.to_s).path
    rescue URI::InvalidURIError
      path.to_s.split("?").first
    end

    # Strip query strings from URLs inside exception messages so API keys never leak into DB logs.
    def scrub_error_message(message)
      message.to_s.gsub(/\?[^\s"']+/, "?[FILTERED]")
    end
  end
end
