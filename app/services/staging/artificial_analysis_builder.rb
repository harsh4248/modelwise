require "bigdecimal"
require "date"

module Staging
  class ArtificialAnalysisBuilder
    class InvalidPayloadError < StandardError; end

    UNIQUE_INDEX = :index_stg_aa_models_on_raw_payload_and_slug
    SCORE_SCALE = 4

    def self.call(raw_payload: nil)
      new(raw_payload: raw_payload).call
    end

    def initialize(raw_payload: nil)
      @raw_payload = raw_payload || latest_succeeded_payload
    end

    def call
      validate_payload!

      rows = @raw_payload.payload["data"]
      records = rows.filter_map { |row| build_record(row) }
      return 0 if records.empty?

      StgArtificialAnalysisModel.transaction do
        StgArtificialAnalysisModel.upsert_all(records, unique_by: UNIQUE_INDEX)
      end

      records.size
    end

    private

    def latest_succeeded_payload
      RawPayload.joins(:source_run)
        .where(source: "artificial_analysis", source_runs: { status: "succeeded" })
        .latest_first
        .first
    end

    def validate_payload!
      raise InvalidPayloadError, "No succeeded Artificial Analysis raw_payload found" if @raw_payload.nil?
      raise InvalidPayloadError, "Expected source 'artificial_analysis', got '#{@raw_payload.source}'" unless @raw_payload.source == "artificial_analysis"
      raise InvalidPayloadError, "Refusing to stage payload from non-succeeded run (#{@raw_payload.source_run.status})" unless @raw_payload.source_run.succeeded?

      unless @raw_payload.payload.is_a?(Hash) && @raw_payload.payload["data"].is_a?(Array)
        raise InvalidPayloadError, "Raw payload ##{@raw_payload.id} is missing a 'data' array"
      end
    end

    def build_record(row)
      return nil unless row.is_a?(Hash)
      return nil if row["slug"].blank? || row["name"].blank?

      {
        raw_payload_id: @raw_payload.id,
        source_run_id: @raw_payload.source_run_id,
        aa_model_id: row["id"],
        aa_slug: row["slug"],
        name: row["name"],
        creator_name: row.dig("model_creator", "name"),
        release_date: parse_date(row["release_date"]),
        input_price_per_million: Staging::Normalizers.per_million_price(row.dig("pricing", "price_1m_input_tokens")),
        output_price_per_million: Staging::Normalizers.per_million_price(row.dig("pricing", "price_1m_output_tokens")),
        cached_input_price_per_million: Staging::Normalizers.per_million_price(row.dig("pricing", "price_1m_cache_hit_tokens")),
        cache_write_price_per_million: Staging::Normalizers.per_million_price(row.dig("pricing", "price_1m_cache_write_tokens")),
        tokens_per_second: Staging::Normalizers.positive_decimal(row.dig("performance_v3", "mean_output_tokens_per_second")),
        time_to_first_token_ms: Staging::Normalizers.seconds_to_ms(row.dig("performance_v3", "mean_time_to_first_token_seconds")),
        evaluations: extract_evaluations(row),
        fetched_at: @raw_payload.fetched_at
      }
    end

    def parse_date(raw_date)
      return nil if raw_date.blank?

      Date.iso8601(raw_date.to_s.strip)
    rescue Date::Error
      nil
    end

    def extract_evaluations(row)
      raw_evals = row["evaluations"]
      return {} unless raw_evals.is_a?(Hash)

      raw_evals.each_with_object({}) do |(metric_name, raw_score), cleaned|
        next if raw_score.nil?

        score = parse_non_negative_score(raw_score)
        next if score.nil?

        cleaned[metric_name.to_s.strip.downcase] = score.to_s("F")
      end
    end

    def parse_non_negative_score(raw_score)
      decimal = BigDecimal(raw_score.to_s.strip)
      return nil if decimal.negative?

      decimal.round(SCORE_SCALE)
    rescue ArgumentError, TypeError
      nil
    end
  end
end
