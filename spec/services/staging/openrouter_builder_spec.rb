require "rails_helper"

RSpec.describe Staging::OpenrouterBuilder do
  let(:fetched_at) { Time.utc(2026, 12, 15, 3, 36, 12) }

  let(:sample_payload_hash) do
    {
      "data" => [
        {
          "id" => "openai/gpt-6.3-astra",
          "canonical_slug" => "openai/gpt-6.3-astra-20261211",
          "name" => "OpenAI: GPT-6.3 Astra",
          "context_length" => 1_050_000,
          "top_provider" => { "max_completion_tokens" => 128_000 },
          "pricing" => {
            "prompt" => "0.000008",
            "completion" => "0.00004",
            "input_cache_read" => "0.0000004",
            "input_cache_write" => "0.00001",
            "overrides" => [
              {
                "min_prompt_tokens" => 272_000,
                "prompt" => "0.000016",
                "completion" => "0.00006",
                "input_cache_read" => "0.0000008",
                "input_cache_write" => "0.00002"
              }
            ]
          },
          "architecture" => {
            "input_modalities" => %w[file image text audio],
            "output_modalities" => %w[text]
          },
          "reasoning" => { "mandatory" => true },
          "supported_parameters" => %w[max_tokens reasoning response_format structured_outputs tools]
        },
        {
          "id" => "openrouter/auto",
          "canonical_slug" => "openrouter/auto",
          "name" => "Auto Router",
          "context_length" => 0,
          "top_provider" => { "max_completion_tokens" => nil },
          "pricing" => {
            "prompt" => "-1",
            "completion" => "-1"
          },
          "architecture" => { "input_modalities" => %w[text] },
          "supported_parameters" => %w[temperature]
        }
      ]
    }
  end

  def create_succeeded_openrouter_payload(body_hash = sample_payload_hash)
    run = SourceRun.start!(source: "openrouter")
    raw_payload = RawPayload.capture!(
      source_run: run,
      raw_body: JSON.generate(body_hash),
      endpoint: "/api/v1/models",
      content_type: "application/json",
      http_status: 200,
      fetched_at: fetched_at
    )
    run.mark_succeeded!(rows_loaded: 1)
    raw_payload
  end

  describe ".call" do
    it "stages models with normalized per-1M pricing, tiers, capabilities, and clean null handling" do
      raw_payload = create_succeeded_openrouter_payload

      count = described_class.call(raw_payload: raw_payload)

      expect(count).to eq(2)
      expect(StgOpenrouterModel.for_payload(raw_payload).count).to eq(2)

      astra = StgOpenrouterModel.find_by!(raw_payload: raw_payload, openrouter_id: "openai/gpt-6.3-astra")
      expect(astra.canonical_slug).to eq("openai/gpt-6.3-astra-20261211")
      expect(astra.name).to eq("OpenAI: GPT-6.3 Astra")
      expect(astra.context_window).to eq(1_050_000)
      expect(astra.max_output_tokens).to eq(128_000)
      expect(astra.input_price_per_million).to eq(BigDecimal("8.0"))
      expect(astra.output_price_per_million).to eq(BigDecimal("40.0"))
      expect(astra.cached_input_price_per_million).to eq(BigDecimal("0.4"))
      expect(astra.cache_write_price_per_million).to eq(BigDecimal("10.0"))
      expect(astra.fetched_at).to eq(fetched_at)
      expect(astra.capabilities).to eq(
        "vision" => true,
        "audio" => true,
        "file" => true,
        "tool_calling" => true,
        "structured_output" => true,
        "reasoning" => true
      )
      expect(astra.pricing_tiers).to eq(
        [
          {
            "min_prompt_tokens" => 272_000,
            "input_price_per_million" => "16.0",
            "output_price_per_million" => "60.0",
            "cached_input_price_per_million" => "0.8",
            "cache_write_price_per_million" => "20.0"
          }
        ]
      )

      auto = StgOpenrouterModel.find_by!(raw_payload: raw_payload, openrouter_id: "openrouter/auto")
      expect(auto.context_window).to be_nil
      expect(auto.max_output_tokens).to be_nil
      expect(auto.input_price_per_million).to be_nil
      expect(auto.output_price_per_million).to be_nil
      expect(auto.pricing_tiers).to eq([])
      expect(auto.capabilities).to eq(
        "vision" => false,
        "audio" => false,
        "file" => false,
        "tool_calling" => false,
        "structured_output" => false,
        "reasoning" => false
      )
    end

    it "is idempotent when re-run on the same raw_payload" do
      raw_payload = create_succeeded_openrouter_payload

      described_class.call(raw_payload: raw_payload)

      expect {
        described_class.call(raw_payload: raw_payload)
      }.not_to change(StgOpenrouterModel, :count)
    end

    it "refuses to stage payloads from failed or running source_runs" do
      failed_run = SourceRun.start!(source: "openrouter")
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
