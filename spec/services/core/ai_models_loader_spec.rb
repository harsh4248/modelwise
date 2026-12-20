require "rails_helper"

RSpec.describe Core::AiModelsLoader do
  let!(:openai) { Provider.create!(slug: "openai", name: "OpenAI") }
  let(:or_fetched_at) { Time.utc(2026, 12, 15, 3, 36, 12) }
  let(:aa_fetched_at) { Time.utc(2026, 12, 15, 3, 36, 38) }

  let(:crosswalk) do
    entry = Staging::TrackedModels::Entry.new(
      slug: "gpt-6.3-astra",
      name: "GPT-6.3 Astra",
      provider_slug: "openai",
      openrouter_id: "openai/gpt-6.3-astra",
      artificial_analysis_slug: "gpt-6-3-astra"
    )
    instance_double(Staging::TrackedModels, all: [ entry ])
  end

  def stage_pair
    or_run = SourceRun.start!(source: "openrouter")
    or_payload = RawPayload.capture!(
      source_run: or_run,
      raw_body: JSON.generate(
        "data" => [
          {
            "id" => "openai/gpt-6.3-astra",
            "canonical_slug" => "openai/gpt-6.3-astra-20261211",
            "name" => "OpenAI: GPT-6.3 Astra",
            "context_length" => 1_050_000,
            "top_provider" => { "max_completion_tokens" => 128_000 },
            "pricing" => { "prompt" => "0.000008", "completion" => "0.00004" },
            "architecture" => { "input_modalities" => %w[image text] },
            "supported_parameters" => %w[tools structured_outputs reasoning]
          }
        ]
      ),
      http_status: 200,
      fetched_at: or_fetched_at
    )
    or_run.mark_succeeded!(rows_loaded: 1)
    Staging::OpenrouterBuilder.call(raw_payload: or_payload)

    aa_run = SourceRun.start!(source: "artificial_analysis")
    aa_payload = RawPayload.capture!(
      source_run: aa_run,
      raw_body: JSON.generate(
        "data" => [
          {
            "slug" => "gpt-6-3-astra",
            "name" => "GPT-6.3 Astra (Max)",
            "pricing" => { "price_1m_input_tokens" => 8, "price_1m_output_tokens" => 40 },
            "performance_v3" => {
              "mean_output_tokens_per_second" => 62,
              "mean_time_to_first_token_seconds" => 138.61
            },
            "evaluations" => { "artificial_analysis_intelligence_index" => 64 }
          }
        ]
      ),
      http_status: 200,
      fetched_at: aa_fetched_at
    )
    aa_run.mark_succeeded!(rows_loaded: 1)
    Staging::ArtificialAnalysisBuilder.call(raw_payload: aa_payload)

    [ or_payload, aa_payload ]
  end

  it "loads tracked ai_models using OpenRouter specs/capabilities and Artificial Analysis speed/TTFT" do
    or_payload, aa_payload = stage_pair

    count = described_class.call(
      crosswalk: crosswalk,
      openrouter_payload: or_payload,
      aa_payload: aa_payload
    )

    expect(count).to eq(1)
    model = AiModel.find_by!(slug: "gpt-6.3-astra")
    expect(model.provider).to eq(openai)
    expect(model.name).to eq("GPT-6.3 Astra")
    expect(model.api_identifier).to eq("openai/gpt-6.3-astra-20261211")
    expect(model.context_window).to eq(1_050_000)
    expect(model.max_output_tokens).to eq(128_000)
    expect(model.tokens_per_second).to eq(BigDecimal("62.0"))
    expect(model.time_to_first_token_ms).to eq(138_610)
    expect(model.capabilities).to include("vision" => true, "tool_calling" => true, "structured_output" => true)
    expect(model.last_synced_at).to eq(aa_fetched_at)
  end

  it "is idempotent when replayed on the same Silver snapshots" do
    or_payload, aa_payload = stage_pair

    described_class.call(crosswalk: crosswalk, openrouter_payload: or_payload, aa_payload: aa_payload)
    original_updated_at = AiModel.find_by!(slug: "gpt-6.3-astra").updated_at

    expect {
      described_class.call(crosswalk: crosswalk, openrouter_payload: or_payload, aa_payload: aa_payload)
    }.not_to change(AiModel, :count)

    expect(AiModel.find_by!(slug: "gpt-6.3-astra").updated_at).to eq(original_updated_at)
  end
end
