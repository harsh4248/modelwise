require "rails_helper"

RSpec.describe Recommendations::ChartData do
  let!(:openai) { Provider.create!(slug: "openai", name: "OpenAI") }
  let!(:anthropic) { Provider.create!(slug: "anthropic", name: "Anthropic") }
  let!(:coding_task) do
    TaskType.create!(
      slug: "coding",
      name: "Coding",
      description: "Coding tasks",
      typical_input_tokens: 10_000,
      typical_output_tokens: 2_500
    )
  end
  let(:effective_at) { Time.utc(2026, 12, 20, 12, 0, 0) }

  def add_model(provider:, slug:, name:, input_price:, output_price:, score:, tps:, ttft_ms:)
    model = AiModel.create!(
      provider: provider,
      slug: slug,
      name: name,
      api_identifier: "#{provider.slug}/#{slug}",
      context_window: 1_000_000,
      tokens_per_second: tps ? BigDecimal(tps.to_s) : nil,
      time_to_first_token_ms: ttft_ms,
      last_synced_at: effective_at
    )
    ModelPrice.record_price!(
      ai_model: model,
      source: "openrouter",
      input_price_per_million: BigDecimal(input_price.to_s),
      output_price_per_million: BigDecimal(output_price.to_s),
      effective_at: effective_at
    )
    if score
      Benchmark.create!(
        ai_model: model,
        name: "artificial_analysis_engineering_index",
        source: "artificial_analysis",
        score: BigDecimal(score.to_s),
        unit: "score",
        measured_at: Date.new(2026, 12, 20)
      )
    end
    model
  end

  describe ".build" do
    it "identifies the Pareto value frontier and sorts speed bars fastest-first" do
      # cheap-ok: $2.25/1K, score 40 -> Pareto-optimal (cheapest)
      add_model(provider: anthropic, slug: "cheap-ok", name: "Cheap OK", input_price: 0.1, output_price: 0.5, score: 40, tps: 200, ttft_ms: 2_000)
      # dominated: $22.50/1K, score 35 -> NOT Pareto (more expensive AND lower score than cheap-ok)
      add_model(provider: openai, slug: "dominated", name: "Dominated", input_price: 1.0, output_price: 5.0, score: 35, tps: 100, ttft_ms: 5_000)
      # flagship: $180/1K, score 68 -> Pareto-optimal (highest score)
      add_model(provider: openai, slug: "flagship", name: "Flagship", input_price: 8.0, output_price: 40.0, score: 68, tps: 60, ttft_ms: 50_000)

      result = Recommendations::Engine.call(task_type: coding_task)
      charts = described_class.build(result)

      expect(charts.scatter).not_to be_nil
      pareto_slugs = charts.scatter.points.select(&:pareto_optimal).map(&:slug)
      expect(pareto_slugs).to match_array(%w[cheap-ok flagship])
      expect(charts.scatter.frontier_polyline.split(" ").size).to eq(2)

      expect(charts.speed_bars.map(&:slug)).to eq(%w[cheap-ok dominated flagship])
      expect(charts.speed_bars.first.width_pct).to eq(100.0)
      expect(charts.speed_bars.second.width_pct).to eq(50.0)
    end

    it "omits the scatter chart cleanly when fewer than 2 benchmarked models exist" do
      add_model(provider: openai, slug: "solo", name: "Solo", input_price: 1.0, output_price: 2.0, score: 50, tps: 120, ttft_ms: 1_500)

      result = Recommendations::Engine.call(task_type: coding_task)
      charts = described_class.build(result)

      expect(charts.scatter).to be_nil
      expect(charts.speed_bars.size).to eq(1)
    end
  end
end
