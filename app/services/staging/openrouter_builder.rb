module Staging
  class OpenrouterBuilder
    class InvalidPayloadError < StandardError; end

    UNIQUE_INDEX = :index_stg_openrouter_models_on_raw_payload_and_model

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

      StgOpenrouterModel.transaction do
        StgOpenrouterModel.upsert_all(records, unique_by: UNIQUE_INDEX)
      end

      records.size
    end

    private

    def latest_succeeded_payload
      RawPayload.joins(:source_run)
        .where(source: "openrouter", source_runs: { status: "succeeded" })
        .latest_first
        .first
    end

    def validate_payload!
      raise InvalidPayloadError, "No succeeded OpenRouter raw_payload found" if @raw_payload.nil?
      raise InvalidPayloadError, "Expected source 'openrouter', got '#{@raw_payload.source}'" unless @raw_payload.source == "openrouter"
      raise InvalidPayloadError, "Refusing to stage payload from non-succeeded run (#{@raw_payload.source_run.status})" unless @raw_payload.source_run.succeeded?

      unless @raw_payload.payload.is_a?(Hash) && @raw_payload.payload["data"].is_a?(Array)
        raise InvalidPayloadError, "Raw payload ##{@raw_payload.id} is missing a 'data' array"
      end
    end

    def build_record(row)
      return nil unless row.is_a?(Hash)
      return nil if row["id"].blank? || row["name"].blank?

      {
        raw_payload_id: @raw_payload.id,
        source_run_id: @raw_payload.source_run_id,
        openrouter_id: row["id"],
        canonical_slug: row["canonical_slug"],
        name: row["name"],
        context_window: Staging::Normalizers.positive_integer(row["context_length"]),
        max_output_tokens: Staging::Normalizers.positive_integer(row.dig("top_provider", "max_completion_tokens")),
        input_price_per_million: Staging::Normalizers.per_token_to_per_million(row.dig("pricing", "prompt")),
        output_price_per_million: Staging::Normalizers.per_token_to_per_million(row.dig("pricing", "completion")),
        cached_input_price_per_million: Staging::Normalizers.per_token_to_per_million(row.dig("pricing", "input_cache_read")),
        cache_write_price_per_million: Staging::Normalizers.per_token_to_per_million(row.dig("pricing", "input_cache_write")),
        pricing_tiers: extract_pricing_tiers(row),
        capabilities: extract_capabilities(row),
        fetched_at: @raw_payload.fetched_at
      }
    end

    def extract_pricing_tiers(row)
      Array(row.dig("pricing", "overrides")).filter_map do |override|
        next nil unless override.is_a?(Hash)

        min_prompt_tokens = Staging::Normalizers.positive_integer(override["min_prompt_tokens"])
        input_price = Staging::Normalizers.per_token_to_per_million(override["prompt"])
        output_price = Staging::Normalizers.per_token_to_per_million(override["completion"])
        next nil if min_prompt_tokens.nil? || input_price.nil? || output_price.nil?

        cached_input = Staging::Normalizers.per_token_to_per_million(override["input_cache_read"])
        cache_write = Staging::Normalizers.per_token_to_per_million(override["input_cache_write"])

        {
          "min_prompt_tokens" => min_prompt_tokens,
          "input_price_per_million" => input_price.to_s("F"),
          "output_price_per_million" => output_price.to_s("F"),
          "cached_input_price_per_million" => cached_input&.to_s("F"),
          "cache_write_price_per_million" => cache_write&.to_s("F")
        }
      end
    end

    def extract_capabilities(row)
      modalities = Array(row.dig("architecture", "input_modalities"))
      params = Array(row["supported_parameters"])

      {
        "vision" => modalities.include?("image"),
        "audio" => modalities.include?("audio"),
        "file" => modalities.include?("file"),
        "tool_calling" => params.include?("tools"),
        "structured_output" => params.include?("structured_outputs") || params.include?("response_format"),
        "reasoning" => params.include?("reasoning") || row.dig("reasoning", "mandatory") == true
      }
    end
  end
end
