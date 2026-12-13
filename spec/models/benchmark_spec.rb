require "rails_helper"

RSpec.describe Benchmark, type: :model do
  let(:provider) { Provider.create!(slug: "openai", name: "OpenAI") }
  let(:ai_model) { AiModel.create!(provider: provider, slug: "gpt-6.3-astra", name: "GPT-6.3 Astra") }

  describe "validations and database constraints" do
    it "requires an explicit unit (no default) and stores append-only history across dates" do
      no_unit = described_class.new(
        ai_model: ai_model,
        name: "artificial_analysis_intelligence_index",
        score: 64.0,
        source: "artificial_analysis",
        measured_at: Date.new(2026, 12, 1)
      )
      expect(no_unit.unit).to be_nil
      expect(no_unit).not_to be_valid

      first = described_class.create!(
        ai_model: ai_model,
        name: " Artificial_Analysis_Intelligence_Index ",
        score: 64.0,
        unit: "score",
        source: "artificial_analysis",
        measured_at: Date.new(2026, 12, 1)
      )
      second = described_class.create!(
        ai_model: ai_model,
        name: "artificial_analysis_intelligence_index",
        score: 65.5,
        unit: "score",
        source: "artificial_analysis",
        measured_at: Date.new(2026, 12, 12)
      )

      expect(first.name).to eq("artificial_analysis_intelligence_index")
      expect(ai_model.benchmarks.latest_first).to eq([ second, first ])
    end

    it "enforces unit-specific score bounds (percent <= 100, ratio <= 1) at the database level" do
      bad_percent = described_class.new(
        ai_model: ai_model,
        name: "swe_bench_verified",
        score: 105.0,
        unit: "percent",
        source: "artificial_analysis",
        measured_at: Date.new(2026, 12, 12)
      )
      expect(bad_percent).not_to be_valid
      expect {
        bad_percent.save!(validate: false)
      }.to raise_error(ActiveRecord::StatementInvalid, /benchmarks_score_unit_bounds_check/)

      bad_ratio = described_class.new(
        ai_model: ai_model,
        name: "mmlu_pro",
        score: 71.0,
        unit: "ratio",
        source: "artificial_analysis",
        measured_at: Date.new(2026, 12, 12)
      )
      expect(bad_ratio).not_to be_valid
      expect {
        bad_ratio.save!(validate: false)
      }.to raise_error(ActiveRecord::StatementInvalid, /benchmarks_score_unit_bounds_check/)

      elo = described_class.create!(
        ai_model: ai_model,
        name: "design_arena_agents",
        score: 1437,
        unit: "elo",
        source: "openrouter",
        measured_at: Date.new(2026, 12, 12)
      )
      expect(elo).to be_persisted
    end

    it "prevents duplicate observations for the same model, benchmark, source, and date" do
      described_class.create!(
        ai_model: ai_model,
        name: "artificial_analysis_coding_index",
        score: 68.0,
        unit: "score",
        source: "artificial_analysis",
        measured_at: Date.new(2026, 12, 12)
      )

      duplicate = described_class.new(
        ai_model: ai_model,
        name: "artificial_analysis_coding_index",
        score: 69.0,
        unit: "score",
        source: "artificial_analysis",
        measured_at: Date.new(2026, 12, 12)
      )
      expect(duplicate).not_to be_valid
    end

    it "enforces composite lineage foreign keys against source_runs and raw_payloads" do
      run = SourceRun.start!(source: "artificial_analysis")
      other_run = SourceRun.start!(source: "openrouter")
      other_payload = RawPayload.capture!(source_run: other_run, raw_body: '{"data":[]}', http_status: 200)

      mismatched = described_class.new(
        ai_model: ai_model,
        name: "artificial_analysis_coding_index",
        score: 68.0,
        unit: "score",
        source: "artificial_analysis",
        measured_at: Date.new(2026, 12, 12),
        source_run: run,
        raw_payload: other_payload
      )

      expect {
        mismatched.save!(validate: false)
      }.to raise_error(ActiveRecord::InvalidForeignKey, /fk_benchmarks_raw_payload_and_run/)
    end
  end
end
