require "rails_helper"

RSpec.describe Pipeline::Sync do
  let!(:openai) { Provider.create!(slug: "openai", name: "OpenAI") }
  let(:fetched_at) { Time.utc(2026, 12, 15, 3, 36, 12) }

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

  def create_raw_snapshots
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
            "pricing" => {
              "prompt" => "0.000008",
              "completion" => "0.00004",
              "overrides" => [
                { "min_prompt_tokens" => 272_000, "prompt" => "0.000016", "completion" => "0.00006" }
              ]
            },
            "architecture" => { "input_modalities" => %w[image text] },
            "supported_parameters" => %w[tools structured_outputs reasoning]
          }
        ]
      ),
      http_status: 200,
      fetched_at: fetched_at
    )
    or_run.mark_succeeded!(rows_loaded: 1)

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
            "evaluations" => {
              "artificial_analysis_intelligence_index" => 64,
              "artificial_analysis_engineering_index" => 68
            }
          }
        ]
      ),
      http_status: 200,
      fetched_at: fetched_at
    )
    aa_run.mark_succeeded!(rows_loaded: 1)

    [ or_payload, aa_payload ]
  end

  it "runs Bronze -> Silver -> Gold end-to-end and is 100% idempotent when run twice" do
    or_payload, aa_payload = create_raw_snapshots

    first = described_class.call(crosswalk: crosswalk, openrouter_payload: or_payload, aa_payload: aa_payload)
    expect(first.staged_openrouter).to eq(1)
    expect(first.staged_artificial_analysis).to eq(1)
    expect(first.models_loaded).to eq(1)
    expect(first.prices_recorded).to eq(3)
    expect(first.benchmarks_inserted).to eq(2)

    second = described_class.call(crosswalk: crosswalk, openrouter_payload: or_payload, aa_payload: aa_payload)
    expect(second.prices_recorded).to eq(0)
    expect(second.benchmarks_inserted).to eq(0)

    expect(StgOpenrouterModel.count).to eq(1)
    expect(StgArtificialAnalysisModel.count).to eq(1)
    expect(AiModel.count).to eq(1)
    expect(ModelPrice.count).to eq(3)
    expect(Benchmark.count).to eq(2)
  end
end
