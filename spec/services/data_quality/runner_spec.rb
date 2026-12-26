require "rails_helper"

RSpec.describe DataQuality::Runner do
  let(:now) { Time.utc(2026, 12, 24, 12, 0, 0) }
  let!(:openai) { Provider.create!(slug: "openai", name: "OpenAI") }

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

  def create_payload(source:, fetched_at:, body:, status: "succeeded")
    run = SourceRun.start!(source: source)
    payload = RawPayload.capture!(
      source_run: run,
      raw_body: JSON.generate(body),
      http_status: status == "succeeded" ? 200 : 502,
      fetched_at: fetched_at
    )
    if status == "succeeded"
      run.mark_succeeded!(rows_loaded: 1)
    else
      run.mark_failed!(error_class: "Ingestion::HttpError", error_message: "HTTP 502")
    end
    payload
  end

  def valid_openrouter_body
    normal_row = {
      "id" => "openai/gpt-6.3-astra",
      "name" => "OpenAI: GPT-6.3 Astra",
      "context_length" => 1_050_000,
      "pricing" => { "prompt" => "0.000008", "completion" => "0.00004" },
      "extra_new_field" => "ignored"
    }
    # 9 normal rows + 1 special router row (90.0% presence on context_length/pricing -> PASS)
    {
      "data" => [
        { "id" => "openrouter/auto", "name" => "Auto Router", "pricing" => nil },
        *Array.new(9) { normal_row }
      ]
    }
  end

  def valid_aa_body
    {
      "data" => [
        {
          "slug" => "legacy-unmeasured",
          "name" => "Legacy Unmeasured",
          "pricing" => { "price_1m_input_tokens" => 1, "price_1m_output_tokens" => 2 },
          "performance_v3" => nil,
          "evaluations" => {}
        },
        {
          "slug" => "gpt-6-3-astra",
          "name" => "GPT-6.3 Astra",
          "pricing" => { "price_1m_input_tokens" => 8, "price_1m_output_tokens" => 40 },
          "performance_v3" => {
            "mean_output_tokens_per_second" => 62,
            "mean_time_to_first_token_seconds" => 1.5
          },
          "evaluations" => { "artificial_analysis_intelligence_index" => 64 }
        }
      ]
    }
  end

  def seed_healthy_gold(or_input: "8", or_output: "40", aa_input: "8", aa_output: "40")
    model = AiModel.create!(
      provider: openai,
      slug: "gpt-6.3-astra",
      name: "GPT-6.3 Astra",
      api_identifier: "openai/gpt-6.3-astra"
    )
    ModelPrice.record_price!(
      ai_model: model,
      source: "openrouter",
      input_price_per_million: BigDecimal(or_input),
      output_price_per_million: BigDecimal(or_output),
      effective_at: now - 1.hour
    )
    if aa_input && aa_output
      ModelPrice.record_price!(
        ai_model: model,
        source: "artificial_analysis",
        input_price_per_million: BigDecimal(aa_input),
        output_price_per_million: BigDecimal(aa_output),
        effective_at: now - 1.hour
      )
    end
    Benchmark.create!(
      ai_model: model,
      name: "artificial_analysis_intelligence_index",
      source: "artificial_analysis",
      score: BigDecimal("64"),
      unit: "score",
      measured_at: Date.new(2026, 12, 24)
    )
    model
  end

  def find_check(report, name, source = nil)
    report.checks.find { |c| c.name == name && (source.nil? || c.source == source) }
  end

  describe ".call" do
    it "returns :pass overall when both sources are fresh, schemas match, coverage is complete, and prices agree" do
      create_payload(source: "openrouter", fetched_at: now - 2.hours, body: valid_openrouter_body)
      create_payload(source: "artificial_analysis", fetched_at: now - 6.hours, body: valid_aa_body)
      seed_healthy_gold(or_input: "8", or_output: "40", aa_input: "9.6", aa_output: "40") # exact 20.0% boundary -> PASS

      report = described_class.call(now: now, crosswalk: crosswalk)

      expect(report.status).to eq(:pass)
      expect(report.checks.map(&:status)).to all(eq(:pass))
    end

    it "flags freshness :warn at 13h for openrouter and :fail at >48h for artificial_analysis, ignoring failed runs" do
      create_payload(source: "openrouter", fetched_at: now - 13.hours, body: valid_openrouter_body)
      create_payload(source: "openrouter", fetched_at: now - 1.hour, body: valid_openrouter_body, status: "failed")
      create_payload(source: "artificial_analysis", fetched_at: now - 50.hours, body: valid_aa_body)
      seed_healthy_gold

      report = described_class.call(now: now, crosswalk: crosswalk)

      expect(find_check(report, "freshness", "openrouter").status).to eq(:warn)
      expect(find_check(report, "freshness", "artificial_analysis").status).to eq(:fail)
      expect(report.status).to eq(:fail)
    end

    it "flags schema_drift :fail when a required key disappears across all rows" do
      drifted_or = {
        "data" => [
          {
            "id" => "openai/gpt-6.3-astra",
            "name" => "GPT-6.3 Astra",
            "pricing" => { "prompt" => "0.000008", "completion" => "0.00004" }
          }
        ]
      }
      create_payload(source: "openrouter", fetched_at: now - 1.hour, body: drifted_or)
      create_payload(source: "artificial_analysis", fetched_at: now - 1.hour, body: valid_aa_body)
      seed_healthy_gold

      report = described_class.call(now: now, crosswalk: crosswalk)

      drift = find_check(report, "schema_drift", "openrouter")
      expect(drift.status).to eq(:fail)
      expect(drift.summary).to include("context_length")
      expect(find_check(report, "schema_drift", "artificial_analysis").status).to eq(:pass)
    end

    it "flags schema_drift :warn when a required key drops below 90% presence (partial drift)" do
      partial_or = {
        "data" => [
          {
            "id" => "openai/gpt-6.3-astra",
            "name" => "GPT-6.3 Astra",
            "context_length" => 1_050_000,
            "pricing" => { "prompt" => "0.000008", "completion" => "0.00004" }
          },
          *Array.new(4) do
            {
              "id" => "other/model",
              "name" => "Other Model",
              "pricing" => { "prompt" => "0.000001", "completion" => "0.000002" }
            }
          end
        ]
      }
      create_payload(source: "openrouter", fetched_at: now - 1.hour, body: partial_or)
      create_payload(source: "artificial_analysis", fetched_at: now - 1.hour, body: valid_aa_body)
      seed_healthy_gold

      report = described_class.call(now: now, crosswalk: crosswalk)
      drift = find_check(report, "schema_drift", "openrouter")

      expect(drift.status).to eq(:warn)
      expect(drift.details).to include("context_length present in 20.0% (1/5)")
    end

    it "flags crosswalk_coverage :fail when a tracked model is missing from Gold and :warn when benchmarks are missing" do
      create_payload(source: "openrouter", fetched_at: now - 1.hour, body: valid_openrouter_body)
      create_payload(source: "artificial_analysis", fetched_at: now - 1.hour, body: valid_aa_body)

      missing_report = described_class.call(now: now, crosswalk: crosswalk)
      expect(find_check(missing_report, "crosswalk_coverage").status).to eq(:fail)
      expect(find_check(missing_report, "crosswalk_coverage").details.first).to include("gpt-6.3-astra")

      model = AiModel.create!(provider: openai, slug: "gpt-6.3-astra", name: "GPT-6.3 Astra", api_identifier: "openai/gpt-6.3-astra")
      ModelPrice.record_price!(
        ai_model: model,
        source: "openrouter",
        input_price_per_million: BigDecimal("8"),
        output_price_per_million: BigDecimal("40"),
        effective_at: now - 1.hour
      )

      partial_report = described_class.call(now: now, crosswalk: crosswalk)
      coverage = find_check(partial_report, "crosswalk_coverage")
      expect(coverage.status).to eq(:warn)
      expect(coverage.details.join(" ")).to include("Missing benchmarks: gpt-6.3-astra")
    end

    it "flags price_discrepancy :warn when cross-source prices differ by >20% or free vs paid" do
      create_payload(source: "openrouter", fetched_at: now - 1.hour, body: valid_openrouter_body)
      create_payload(source: "artificial_analysis", fetched_at: now - 1.hour, body: valid_aa_body)
      # Hand calculation: |8 - 10| / min(8, 10) = 2 / 8 = 0.25 = 25.0% > 20%
      seed_healthy_gold(or_input: "8", or_output: "40", aa_input: "10", aa_output: "0")

      report = described_class.call(now: now, crosswalk: crosswalk)
      disc = find_check(report, "price_discrepancy")

      expect(disc.status).to eq(:warn)
      expect(disc.details).to include(match(/gpt-6\.3-astra input:.*25\.0% diff/))
      expect(disc.details).to include(match(/gpt-6\.3-astra output:.*free vs paid/))
      expect(report.status).to eq(:warn)
    end

    it "handles empty database gracefully without crashing" do
      report = described_class.call(now: now, crosswalk: crosswalk)

      expect(report.status).to eq(:fail)
      expect(find_check(report, "freshness", "openrouter").status).to eq(:fail)
      expect(find_check(report, "schema_drift", "openrouter").status).to eq(:fail)
      expect(find_check(report, "crosswalk_coverage").status).to eq(:fail)
      expect(find_check(report, "price_discrepancy").status).to eq(:warn)
    end
  end
end
