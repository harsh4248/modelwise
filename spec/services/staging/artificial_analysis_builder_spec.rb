require "rails_helper"

RSpec.describe Staging::ArtificialAnalysisBuilder do
  let(:fetched_at) { Time.utc(2026, 12, 15, 3, 36, 38) }

  let(:sample_payload_hash) do
    {
      "data" => [
        {
          "id" => "1bb40beb-8574-4b7a-94ed-501ebca201d2",
          "slug" => "gpt-6-3-astra",
          "name" => "GPT-6.3 Astra (Max)",
          "release_date" => "2026-12-11",
          "model_creator" => { "name" => "OpenAI" },
          "pricing" => {
            "price_1m_input_tokens" => 8,
            "price_1m_output_tokens" => 40,
            "price_1m_cache_hit_tokens" => 0.4,
            "price_1m_cache_write_tokens" => 10
          },
          "performance" => {
            "median_output_tokens_per_second" => nil,
            "median_time_to_first_token_seconds" => nil
          },
          "performance_v3" => {
            "mean_output_tokens_per_second" => 62,
            "mean_time_to_first_token_seconds" => 138.61
          },
          "evaluations" => {
            "artificial_analysis_intelligence_index" => 64,
            "artificial_analysis_engineering_index" => 68,
            "artificial_analysis_coding_index" => nil
          }
        },
        {
          "id" => "0081ab31-d10a-44a0-a10d-eee5533fec65",
          "slug" => "glm-4-5v",
          "name" => "GLM-4.5V (Non-reasoning)",
          "release_date" => "2025-08-11",
          "model_creator" => { "name" => "Z AI" },
          "pricing" => {
            "price_1m_input_tokens" => nil,
            "price_1m_output_tokens" => nil,
            "price_1m_cache_hit_tokens" => nil,
            "price_1m_cache_write_tokens" => nil
          },
          "performance_v3" => nil,
          "evaluations" => {
            "artificial_analysis_intelligence_index" => nil,
            "artificial_analysis_coding_index" => nil
          }
        }
      ]
    }
  end

  def create_succeeded_aa_payload(body_hash = sample_payload_hash)
    run = SourceRun.start!(source: "artificial_analysis")
    raw_payload = RawPayload.capture!(
      source_run: run,
      raw_body: JSON.generate(body_hash),
      endpoint: "/api/v2/language/models/free",
      content_type: "application/json",
      http_status: 200,
      fetched_at: fetched_at
    )
    run.mark_succeeded!(rows_loaded: 1)
    raw_payload
  end

  describe ".call" do
    it "stages models with normalized pricing, performance_v3 speed/TTFT, non-nil evaluations, and sparse null handling" do
      raw_payload = create_succeeded_aa_payload

      count = described_class.call(raw_payload: raw_payload)

      expect(count).to eq(2)
      expect(StgArtificialAnalysisModel.for_payload(raw_payload).count).to eq(2)

      astra = StgArtificialAnalysisModel.find_by!(raw_payload: raw_payload, aa_slug: "gpt-6-3-astra")
      expect(astra.creator_name).to eq("OpenAI")
      expect(astra.release_date).to eq(Date.new(2026, 12, 11))
      expect(astra.input_price_per_million).to eq(BigDecimal("8.0"))
      expect(astra.output_price_per_million).to eq(BigDecimal("40.0"))
      expect(astra.cached_input_price_per_million).to eq(BigDecimal("0.4"))
      expect(astra.cache_write_price_per_million).to eq(BigDecimal("10.0"))
      expect(astra.tokens_per_second).to eq(BigDecimal("62.0"))
      expect(astra.time_to_first_token_ms).to eq(138_610)
      expect(astra.fetched_at).to eq(fetched_at)
      expect(astra.evaluations).to eq(
        "artificial_analysis_intelligence_index" => "64.0",
        "artificial_analysis_engineering_index" => "68.0"
      )

      glm = StgArtificialAnalysisModel.find_by!(raw_payload: raw_payload, aa_slug: "glm-4-5v")
      expect(glm.input_price_per_million).to be_nil
      expect(glm.output_price_per_million).to be_nil
      expect(glm.tokens_per_second).to be_nil
      expect(glm.time_to_first_token_ms).to be_nil
      expect(glm.evaluations).to eq({})
    end

    it "is idempotent when re-run on the same raw_payload" do
      raw_payload = create_succeeded_aa_payload

      described_class.call(raw_payload: raw_payload)

      expect {
        described_class.call(raw_payload: raw_payload)
      }.not_to change(StgArtificialAnalysisModel, :count)
    end

    it "refuses to stage payloads from failed or running source_runs" do
      failed_run = SourceRun.start!(source: "artificial_analysis")
      raw_payload = RawPayload.capture!(
        source_run: failed_run,
        raw_body: JSON.generate(sample_payload_hash),
        http_status: 200,
        fetched_at: fetched_at
      )
      failed_run.mark_failed!(error_class: "Ingestion::HttpError", error_message: "boom")

      expect {
        described_class.call(raw_payload: raw_payload)
      }.to raise_error(described_class::InvalidPayloadError, /non-succeeded/)
    end
  end
end
