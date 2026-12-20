require "rails_helper"

RSpec.describe Core::ModelPricesLoader do
  let!(:openai) { Provider.create!(slug: "openai", name: "OpenAI") }
  let!(:astra) { AiModel.create!(provider: openai, slug: "gpt-6.3-astra", name: "GPT-6.3 Astra") }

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

  def stage_openrouter(fetched_at:, prompt:, completion:, overrides: [])
    run = SourceRun.start!(source: "openrouter")
    payload = RawPayload.capture!(
      source_run: run,
      raw_body: JSON.generate(
        "data" => [
          {
            "id" => "openai/gpt-6.3-astra",
            "name" => "OpenAI: GPT-6.3 Astra",
            "pricing" => {
              "prompt" => prompt,
              "completion" => completion,
              "overrides" => overrides
            }
          }
        ]
      ),
      http_status: 200,
      fetched_at: fetched_at
    )
    run.mark_succeeded!(rows_loaded: 1)
    Staging::OpenrouterBuilder.call(raw_payload: payload)
    payload
  end

  def stage_aa(fetched_at:, input:, output:)
    run = SourceRun.start!(source: "artificial_analysis")
    payload = RawPayload.capture!(
      source_run: run,
      raw_body: JSON.generate(
        "data" => [
          {
            "slug" => "gpt-6-3-astra",
            "name" => "GPT-6.3 Astra (Max)",
            "pricing" => {
              "price_1m_input_tokens" => input,
              "price_1m_output_tokens" => output
            }
          }
        ]
      ),
      http_status: 200,
      fetched_at: fetched_at
    )
    run.mark_succeeded!(rows_loaded: 1)
    Staging::ArtificialAnalysisBuilder.call(raw_payload: payload)
    payload
  end

  it "loads independent OpenRouter (base + tiered) and Artificial Analysis prices with lineage, and is idempotent on replay" do
    t1 = Time.utc(2026, 12, 12, 12, 0, 0)
    or_payload = stage_openrouter(
      fetched_at: t1,
      prompt: "0.000008",
      completion: "0.00004",
      overrides: [ { "min_prompt_tokens" => 272_000, "prompt" => "0.000016", "completion" => "0.00006" } ]
    )
    aa_payload = stage_aa(fetched_at: t1, input: 8, output: 40)

    first_result = described_class.call(crosswalk: crosswalk, openrouter_payload: or_payload, aa_payload: aa_payload)
    expect(first_result.recorded).to eq(3)
    expect(first_result.closed_tiers).to eq(0)
    expect(astra.model_prices.current.count).to eq(3)

    or_base = astra.model_prices.for_source("openrouter").find_by!(min_prompt_tokens: 0)
    expect(or_base.input_price_per_million).to eq(BigDecimal("8.0"))
    expect(or_base.raw_payload_id).to eq(or_payload.id)
    expect(or_base.source_run_id).to eq(or_payload.source_run_id)

    # Replaying identical payloads writes zero new rows
    replay_result = described_class.call(crosswalk: crosswalk, openrouter_payload: or_payload, aa_payload: aa_payload)
    expect(replay_result.recorded).to eq(0)
    expect(astra.model_prices.count).to eq(3)
  end

  it "records a new SCD Type 2 version on price change and closes removed long-context tiers" do
    t1 = Time.utc(2026, 12, 12, 12, 0, 0)
    t2 = Time.utc(2026, 12, 15, 12, 0, 0)

    or_t1 = stage_openrouter(
      fetched_at: t1,
      prompt: "0.000008",
      completion: "0.00004",
      overrides: [ { "min_prompt_tokens" => 272_000, "prompt" => "0.000016", "completion" => "0.00006" } ]
    )
    aa_t1 = stage_aa(fetched_at: t1, input: 8, output: 40)
    described_class.call(crosswalk: crosswalk, openrouter_payload: or_t1, aa_payload: aa_t1)

    # Price drops from $8 -> $6 and the 272K override tier is removed
    or_t2 = stage_openrouter(
      fetched_at: t2,
      prompt: "0.000006",
      completion: "0.00003",
      overrides: []
    )
    result = described_class.call(crosswalk: crosswalk, openrouter_payload: or_t2, aa_payload: aa_t1)

    expect(result.recorded).to eq(1)
    expect(result.closed_tiers).to eq(1)

    base_history = astra.model_prices.for_source("openrouter").where(min_prompt_tokens: 0).order(:effective_from)
    expect(base_history.size).to eq(2)
    expect(base_history.first.effective_to).to eq(t2)
    expect(base_history.last.input_price_per_million).to eq(BigDecimal("6.0"))
    expect(base_history.last.effective_to).to be_nil

    removed_tier = astra.model_prices.for_source("openrouter").find_by!(min_prompt_tokens: 272_000)
    expect(removed_tier.effective_to).to eq(t2)
  end
end
