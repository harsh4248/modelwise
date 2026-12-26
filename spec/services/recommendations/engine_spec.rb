require "rails_helper"

RSpec.describe Recommendations::Engine do
  let!(:openai) { Provider.create!(slug: "openai", name: "OpenAI") }
  let!(:anthropic) { Provider.create!(slug: "anthropic", name: "Anthropic") }

  let!(:coding_task) do
    TaskType.create!(
      slug: "coding",
      name: "Coding",
      description: "Code generation and debugging",
      typical_input_tokens: 10_000,
      typical_output_tokens: 2_500
    )
  end

  let!(:long_doc_task) do
    TaskType.create!(
      slug: "long_document_analysis",
      name: "Long-Document Analysis",
      description: "Large PDFs and codebases",
      typical_input_tokens: 250_000,
      typical_output_tokens: 2_000
    )
  end

  let(:effective_at) { Time.utc(2026, 12, 20, 12, 0, 0) }

  def create_model(
    provider:,
    slug:,
    name:,
    context_window: 1_000_000,
    tokens_per_second: "100.0",
    ttft_ms: 5_000,
    capabilities: { "vision" => true, "tool_calling" => true },
    base_price: [ "1.0", "5.0" ],
    tiers: [],
    benchmarks: {}
  )
    model = AiModel.create!(
      provider: provider,
      slug: slug,
      name: name,
      api_identifier: "#{provider.slug}/#{slug}",
      context_window: context_window,
      tokens_per_second: tokens_per_second ? BigDecimal(tokens_per_second) : nil,
      time_to_first_token_ms: ttft_ms,
      capabilities: capabilities,
      last_synced_at: effective_at
    )

    if base_price
      ModelPrice.record_price!(
        ai_model: model,
        source: "openrouter",
        min_prompt_tokens: 0,
        input_price_per_million: BigDecimal(base_price[0]),
        output_price_per_million: BigDecimal(base_price[1]),
        effective_at: effective_at
      )
    end

    tiers.each do |min_tokens, in_price, out_price|
      ModelPrice.record_price!(
        ai_model: model,
        source: "openrouter",
        min_prompt_tokens: min_tokens,
        input_price_per_million: BigDecimal(in_price),
        output_price_per_million: BigDecimal(out_price),
        effective_at: effective_at
      )
    end

    benchmarks.each do |bench_name, score|
      Benchmark.create!(
        ai_model: model,
        name: bench_name,
        source: "artificial_analysis",
        score: BigDecimal(score.to_s),
        unit: "score",
        measured_at: Date.new(2026, 12, 20)
      )
    end

    model
  end

  describe ".call" do
    it "calculates exact BigDecimal cost per 1K requests, savings, and deterministic rankings" do
      # Hand-calculated Coding costs (10,000 in, 2,500 out per request):
      # flagship: (10_000 * 8 + 2_500 * 40) / 1_000 = $180.00 / 1K req
      # budget:   (10_000 * 0.1 + 2_500 * 0.5) / 1_000 = $2.25 / 1K req
      # savings:  180.00 - 2.25 = $177.75 (98.8%)
      create_model(
        provider: openai,
        slug: "gpt-6.3-astra",
        name: "GPT-6.3 Astra",
        tokens_per_second: "62.0",
        ttft_ms: 100_000,
        base_price: [ "8.0", "40.0" ],
        benchmarks: { "artificial_analysis_engineering_index" => 68 }
      )
      create_model(
        provider: anthropic,
        slug: "claude-haiku-5.5",
        name: "Claude Haiku 5.5",
        tokens_per_second: "234.0",
        ttft_ms: 2_000,
        base_price: [ "0.1", "0.5" ],
        benchmarks: { "artificial_analysis_engineering_index" => 37 }
      )

      result = described_class.call(task_type: coding_task)

      expect(result.ranked.size).to eq(2)
      expect(result.excluded).to be_empty
      expect(result.base_weights).to eq({ quality: 0.55, cost: 0.25, speed: 0.20 })

      # With 2 models:
      # flagship: Quality=100, Cost=0, Speed=0 -> 55.0
      # budget:   Quality=0, Cost=100, Speed=100 -> 45.0
      first, second = result.ranked
      expect(first.rank).to eq(1)
      expect(first.ai_model.slug).to eq("gpt-6.3-astra")
      expect(first.total_score).to eq(55.0)
      expect(first.cost_per_1k).to eq(BigDecimal("180"))
      expect(first.savings_vs_max_per_1k).to eq(BigDecimal("0"))

      expect(second.rank).to eq(2)
      expect(second.ai_model.slug).to eq("claude-haiku-5.5")
      expect(second.total_score).to eq(45.0)
      expect(second.cost_per_1k).to eq(BigDecimal("2.25"))
      expect(second.savings_vs_max_per_1k).to eq(BigDecimal("177.75"))
      expect(second.savings_pct_vs_max).to eq(98.8)
      expect(second.reasons.join(" ")).to include("saves $177.75 (98.8%) vs GPT-6.3 Astra")
    end

    it "selects the matching long-context pricing tier for Long-Document Analysis" do
      # At 250,000 input + 2,000 output tokens:
      # claude-haiku-5.5 crosses 100K tier ($0.50/$2.50): (250_000 * 0.5 + 2_000 * 2.5) / 1_000 = $130.00 / 1K
      # gpt-6-luna stays on base tier (272K tier not triggered): (250_000 * 0.1 + 2_000 * 0.5) / 1_000 = $26.00 / 1K
      create_model(
        provider: anthropic,
        slug: "claude-haiku-5.5",
        name: "Claude Haiku 5.5",
        base_price: [ "0.1", "0.5" ],
        tiers: [ [ 100_000, "0.5", "2.5" ] ],
        benchmarks: { "artificial_analysis_intelligence_index" => 30 }
      )
      create_model(
        provider: openai,
        slug: "gpt-6-luna",
        name: "GPT-6 Luna",
        base_price: [ "0.1", "0.5" ],
        tiers: [ [ 272_000, "0.2", "0.75" ] ],
        benchmarks: { "artificial_analysis_intelligence_index" => 30 }
      )

      result = described_class.call(task_type: long_doc_task)

      luna = result.ranked.find { |r| r.ai_model.slug == "gpt-6-luna" }
      haiku = result.ranked.find { |r| r.ai_model.slug == "claude-haiku-5.5" }

      expect(luna.pricing_tier.min_prompt_tokens).to eq(0)
      expect(luna.cost_per_1k).to eq(BigDecimal("26"))

      expect(haiku.pricing_tier.min_prompt_tokens).to eq(100_000)
      expect(haiku.cost_per_1k).to eq(BigDecimal("130"))
      expect(haiku.reasons.join(" ")).to include("100K+ tier")
      expect(result.ranked.first.ai_model.slug).to eq("gpt-6-luna")
    end

    it "supports custom user-editable weights, auto-normalizes them, and respects explicit 0 weights" do
      create_model(
        provider: openai,
        slug: "gpt-6.3-astra",
        name: "GPT-6.3 Astra",
        tokens_per_second: "62.0",
        ttft_ms: 100_000,
        base_price: [ "8.0", "40.0" ],
        benchmarks: { "artificial_analysis_engineering_index" => 68 }
      )
      create_model(
        provider: anthropic,
        slug: "claude-haiku-5.5",
        name: "Claude Haiku 5.5",
        tokens_per_second: "234.0",
        ttft_ms: 2_000,
        base_price: [ "0.1", "0.5" ],
        benchmarks: { "artificial_analysis_engineering_index" => 37 }
      )

      # User passes 20 / 60 / 0 -> normalizes to 25% Quality / 75% Cost / 0% Speed
      result = described_class.call(
        task_type: coding_task,
        weights: { quality: 20, cost: 60, speed: 0 }
      )

      expect(result.custom_weights_applied).to be(true)
      expect(result.base_weights).to eq({ quality: 0.25, cost: 0.75, speed: 0.0 })
      expect(result.ranked.first.ai_model.slug).to eq("claude-haiku-5.5")
      expect(result.ranked.first.total_score).to eq(75.0)
      expect(result.ranked.first.reasons.join(" ")).to include("Speed 0.0%")
    end

    it "re-normalizes effective weights and clearly discloses when speed is unmeasured" do
      create_model(
        provider: openai,
        slug: "gpt-6.3-astra",
        name: "GPT-6.3 Astra",
        tokens_per_second: nil,
        ttft_ms: nil,
        base_price: [ "8.0", "40.0" ],
        benchmarks: { "artificial_analysis_engineering_index" => 68 }
      )
      create_model(
        provider: anthropic,
        slug: "claude-haiku-5.5",
        name: "Claude Haiku 5.5",
        tokens_per_second: "234.0",
        ttft_ms: 2_000,
        base_price: [ "0.1", "0.5" ],
        benchmarks: { "artificial_analysis_engineering_index" => 37 }
      )

      result = described_class.call(task_type: coding_task)
      astra = result.ranked.find { |r| r.ai_model.slug == "gpt-6.3-astra" }

      # Coding base weights: 0.55 Quality, 0.25 Cost, 0.20 Speed
      # Without speed: Quality = 0.55 / 0.80 = 0.6875, Cost = 0.25 / 0.80 = 0.3125, Speed = 0.0
      expect(astra.sub_scores[:speed]).to be_nil
      expect(astra.missing_metrics).to eq([ :speed ])
      expect(astra.effective_weights).to eq({ quality: 0.6875, cost: 0.3125, speed: 0.0 })
      expect(astra.total_score).to eq(68.8)
      expect(astra.reasons.join(" ")).to include("Speed & latency: unmeasured (Speed weight set to 0%)")
      expect(astra.reasons.join(" ")).to include("Quality 68.8% / Cost 31.3% / Speed 0.0%")
    end

    it "excludes models failing hard filters (pricing, context, capability, budget) with exact reasons" do
      create_model(
        provider: openai,
        slug: "eligible-model",
        name: "Eligible Model",
        context_window: 500_000,
        capabilities: { "audio" => true, "vision" => true },
        base_price: [ "1.0", "2.0" ],
        benchmarks: { "artificial_analysis_engineering_index" => 50 }
      )
      create_model(
        provider: anthropic,
        slug: "no-audio-model",
        name: "No Audio Model",
        context_window: 500_000,
        capabilities: { "audio" => false, "vision" => true },
        base_price: [ "1.0", "2.0" ]
      )
      create_model(
        provider: openai,
        slug: "small-context-model",
        name: "Small Context Model",
        context_window: 8_000,
        capabilities: { "audio" => true },
        base_price: [ "1.0", "2.0" ]
      )
      create_model(
        provider: anthropic,
        slug: "over-budget-model",
        name: "Over Budget Model",
        context_window: 500_000,
        capabilities: { "audio" => true },
        base_price: [ "10.0", "40.0" ]
      )
      create_model(
        provider: openai,
        slug: "unpriced-model",
        name: "Unpriced Model",
        context_window: 500_000,
        capabilities: { "audio" => true },
        base_price: nil
      )

      result = described_class.call(
        task_type: coding_task,
        required_capabilities: [ "audio" ],
        max_cost_per_1k: BigDecimal("50")
      )

      expect(result.ranked.map { |r| r.ai_model.slug }).to eq([ "eligible-model" ])
      expect(result.ranked.first.total_score).to eq(100.0)

      excluded_by_slug = result.excluded.index_by { |e| e.ai_model.slug }
      expect(excluded_by_slug.keys).to match_array(%w[no-audio-model small-context-model over-budget-model unpriced-model])
      expect(excluded_by_slug["no-audio-model"].reasons.join).to include("Missing required capability: audio")
      expect(excluded_by_slug["small-context-model"].reasons.join).to include("Context window 8K is below required")
      expect(excluded_by_slug["over-budget-model"].reasons.join).to include("exceeds budget")
      expect(excluded_by_slug["unpriced-model"].reasons.join).to include("No active openrouter price")
    end

    it "handles an empty model catalog cleanly without crashing" do
      result = described_class.call(task_type: coding_task)

      expect(result.ranked).to be_empty
      expect(result.excluded).to be_empty
      expect(result.data_as_of).to be_nil
    end
  end
end
