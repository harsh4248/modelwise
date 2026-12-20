require "rails_helper"

RSpec.describe Core::BenchmarksLoader do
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

  def stage_aa(fetched_at:, evaluations:)
    run = SourceRun.start!(source: "artificial_analysis")
    payload = RawPayload.capture!(
      source_run: run,
      raw_body: JSON.generate(
        "data" => [
          {
            "slug" => "gpt-6-3-astra",
            "name" => "GPT-6.3 Astra (Max)",
            "evaluations" => evaluations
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

  it "loads non-nil Artificial Analysis evaluations with explicit unit, UTC measured_at, and lineage" do
    fetched_at = Time.utc(2026, 12, 15, 3, 36, 38)
    aa_payload = stage_aa(
      fetched_at: fetched_at,
      evaluations: {
        "artificial_analysis_intelligence_index" => 64,
        "artificial_analysis_engineering_index" => 68,
        "artificial_analysis_coding_index" => nil
      }
    )

    inserted = described_class.call(crosswalk: crosswalk, aa_payload: aa_payload)
    expect(inserted).to eq(2)

    intel = astra.benchmarks.find_by!(name: "artificial_analysis_intelligence_index")
    expect(intel.score).to eq(BigDecimal("64.0"))
    expect(intel.unit).to eq("score")
    expect(intel.category).to eq("general")
    expect(intel.source).to eq("artificial_analysis")
    expect(intel.measured_at).to eq(Date.new(2026, 12, 15))
    expect(intel.is_self_reported).to be(false)
    expect(intel.raw_payload_id).to eq(aa_payload.id)

    eng = astra.benchmarks.find_by!(name: "artificial_analysis_engineering_index")
    expect(eng.category).to eq("coding")
  end

  it "is idempotent when re-run on the same date (append-only, no duplicates)" do
    fetched_at = Time.utc(2026, 12, 15, 3, 36, 38)
    aa_payload = stage_aa(
      fetched_at: fetched_at,
      evaluations: { "artificial_analysis_intelligence_index" => 64 }
    )

    expect(described_class.call(crosswalk: crosswalk, aa_payload: aa_payload)).to eq(1)
    expect(described_class.call(crosswalk: crosswalk, aa_payload: aa_payload)).to eq(0)
    expect(astra.benchmarks.count).to eq(1)
  end
end
