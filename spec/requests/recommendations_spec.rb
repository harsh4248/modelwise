require "rails_helper"

RSpec.describe "Recommendations", type: :request do
  let!(:openai) { Provider.create!(slug: "openai", name: "OpenAI") }
  let!(:anthropic) { Provider.create!(slug: "anthropic", name: "Anthropic") }

  let(:effective_at) { Time.utc(2026, 12, 20, 12, 0, 0) }

  def seed_tasks_and_models
    TaskType.create!(
      slug: "coding",
      name: "Coding",
      description: "Code generation and debugging",
      typical_input_tokens: 10_000,
      typical_output_tokens: 2_500
    )
    TaskType.create!(
      slug: "long_document_analysis",
      name: "Long-Document Analysis",
      description: "Large PDFs and codebases",
      typical_input_tokens: 250_000,
      typical_output_tokens: 2_000
    )

    astra = AiModel.create!(
      provider: openai,
      slug: "gpt-6.3-astra",
      name: "GPT-6.3 Astra",
      api_identifier: "openai/gpt-6.3-astra",
      context_window: 1_050_000,
      max_output_tokens: 128_000,
      tokens_per_second: BigDecimal("62"),
      time_to_first_token_ms: 138_610,
      capabilities: { "vision" => true, "audio" => true, "tool_calling" => true },
      last_synced_at: effective_at
    )
    ModelPrice.record_price!(
      ai_model: astra,
      source: "openrouter",
      input_price_per_million: BigDecimal("8"),
      output_price_per_million: BigDecimal("40"),
      effective_at: effective_at
    )
    Benchmark.create!(
      ai_model: astra,
      name: "artificial_analysis_engineering_index",
      source: "artificial_analysis",
      score: BigDecimal("68"),
      unit: "score",
      measured_at: Date.new(2026, 12, 20)
    )
    Benchmark.create!(
      ai_model: astra,
      name: "artificial_analysis_intelligence_index",
      source: "artificial_analysis",
      score: BigDecimal("64"),
      unit: "score",
      measured_at: Date.new(2026, 12, 20)
    )

    haiku = AiModel.create!(
      provider: anthropic,
      slug: "claude-haiku-5.5",
      name: "Claude Haiku 5.5",
      api_identifier: "anthropic/claude-haiku-5.5",
      context_window: 1_000_000,
      max_output_tokens: 64_000,
      tokens_per_second: BigDecimal("234"),
      time_to_first_token_ms: 2_000,
      capabilities: { "vision" => true, "audio" => false, "tool_calling" => true },
      last_synced_at: effective_at
    )
    ModelPrice.record_price!(
      ai_model: haiku,
      source: "openrouter",
      min_prompt_tokens: 0,
      input_price_per_million: BigDecimal("0.1"),
      output_price_per_million: BigDecimal("0.5"),
      effective_at: effective_at
    )
    ModelPrice.record_price!(
      ai_model: haiku,
      source: "openrouter",
      min_prompt_tokens: 100_000,
      input_price_per_million: BigDecimal("0.5"),
      output_price_per_million: BigDecimal("2.5"),
      effective_at: effective_at
    )
    Benchmark.create!(
      ai_model: haiku,
      name: "artificial_analysis_engineering_index",
      source: "artificial_analysis",
      score: BigDecimal("37"),
      unit: "score",
      measured_at: Date.new(2026, 12, 20)
    )
    Benchmark.create!(
      ai_model: haiku,
      name: "artificial_analysis_intelligence_index",
      source: "artificial_analysis",
      score: BigDecimal("30"),
      unit: "score",
      measured_at: Date.new(2026, 12, 20)
    )
  end

  describe "GET /" do
    it "renders an empty state cleanly when no task types are seeded" do
      get root_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("No task types seeded yet")
    end

    it "renders ranked recommendations for the default Coding task with weight transparency" do
      seed_tasks_and_models

      get root_path

      expect(response).to have_http_status(:ok)
      body = response.body
      expect(body).to include("Model Recommendations")
      expect(body).to include("Active Weights (Preset):")
      expect(body).to include("Quality: 55%")
      expect(body).to include("Cost: 25%")
      expect(body).to include("Speed: 20%")
      expect(body).to include("GPT-6.3 Astra")
      expect(body).to include("Claude Haiku 5.5")
      expect(body).to include("Pipeline Monitoring")
      expect(body).to include("Cost vs. Engineering Index")
      expect(body).to include("Output Speed Comparison")
      expect(body).to include("scatter-svg")

      ranked_names = response.parsed_body.css(".ranked-list .model-card h3").map(&:text)
      expect(ranked_names).to eq([ "GPT-6.3 Astra", "Claude Haiku 5.5" ])
    end

    it "applies user-edited weights and re-ranks models transparently" do
      seed_tasks_and_models

      get root_path, params: { task: "coding", quality_weight: 20, cost_weight: 60, speed_weight: 0 }

      expect(response).to have_http_status(:ok)
      body = response.body
      expect(body).to include("Active Weights (Custom):")
      expect(body).to include("Quality: 25%")
      expect(body).to include("Cost: 75%")
      expect(body).to include("Speed: 0%")
      ranked_names = response.parsed_body.css(".ranked-list .model-card h3").map(&:text)
      expect(ranked_names).to eq([ "Claude Haiku 5.5", "GPT-6.3 Astra" ])
    end

    it "filters by capabilities and discloses excluded models with reasons" do
      seed_tasks_and_models

      get root_path, params: { task: "coding", capabilities: [ "audio" ] }

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Ranked Models (1 eligible)")
      expect(response.body).to include("Excluded Models (1)")
      expect(response.body).to include("Missing required capability: audio")
    end

    it "switches to Long-Document Analysis and displays the 100K+ long-context pricing tier" do
      seed_tasks_and_models

      get root_path, params: { task: "long_document_analysis" }

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("100K+ tier")
      expect(response.body).to include("$130.00")
    end
  end
end
