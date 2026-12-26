require "rails_helper"

RSpec.describe "Monitoring", type: :request do
  describe "GET /monitoring" do
    it "renders successfully when no runs or Gold records exist" do
      get monitoring_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Modelwise Pipeline Monitoring")
      expect(response.body).to include("Data Quality Checks")
      expect(response.body).to include("freshness")
      expect(response.body).to include("schema_drift")
      expect(response.body).to include("crosswalk_coverage")
      expect(response.body).to include("price_discrepancy")
      expect(response.body).to include("No ingestion runs recorded yet")
      expect(response.body).to include("openrouter")
      expect(response.body).to include("artificial_analysis")
    end

    it "renders Data Quality check results returned by DataQuality::Runner" do
      fake_report = DataQuality::Runner::Report.new(
        status: :warn,
        checked_at: Time.utc(2026, 12, 26, 12, 0, 0),
        checks: [
          DataQuality::Runner::CheckResult.new(
            name: "price_discrepancy",
            source: "cross_source",
            status: :warn,
            summary: "1 price discrepancy(ies) > 20% across 10 compared models",
            details: [ "gpt-6.3-astra input: openrouter=$8.00 vs artificial_analysis=$12.00 (50.0% diff)" ]
          )
        ]
      )
      allow(DataQuality::Runner).to receive(:call).and_return(fake_report)

      get monitoring_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("status-warn")
      expect(response.body).to include("2026-12-26 12:00:00 UTC")
      expect(response.body).to include("gpt-6.3-astra input: openrouter=$8.00 vs artificial_analysis=$12.00 (50.0% diff)")
    end

    it "links to the recommendations home page in the navigation bar" do
      get monitoring_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Recommendations")
      expect(response.body).to include("Pipeline Monitoring")
    end

    it "renders recent source runs most-recent first with error details and Gold counts" do
      provider = Provider.create!(slug: "openai", name: "OpenAI")
      model = AiModel.create!(
        provider: provider,
        slug: "gpt-6.3-astra",
        name: "GPT-6.3 Astra",
        api_identifier: "openai/gpt-6.3-astra"
      )
      ModelPrice.record_price!(
        ai_model: model,
        source: "openrouter",
        input_price_per_million: BigDecimal("8"),
        output_price_per_million: BigDecimal("40"),
        effective_at: Time.utc(2026, 12, 20, 10, 0, 0)
      )

      older_run = SourceRun.create!(
        source: "openrouter",
        status: "succeeded",
        rows_loaded: 1,
        started_at: Time.utc(2026, 12, 20, 9, 0, 0),
        finished_at: Time.utc(2026, 12, 20, 9, 0, 3)
      )
      newer_failed_run = SourceRun.create!(
        source: "artificial_analysis",
        status: "failed",
        started_at: Time.utc(2026, 12, 20, 11, 0, 0),
        finished_at: Time.utc(2026, 12, 20, 11, 0, 5),
        error_class: "Ingestion::HttpError",
        error_message: "HTTP 503 from /api/v2/language/models/free"
      )

      get monitoring_path

      expect(response).to have_http_status(:ok)
      body = response.body

      expect(body).to include("Ingestion::HttpError")
      expect(body).to include("HTTP 503 from /api/v2/language/models/free")
      expect(body).to include("2026-12-20 11:00:00 UTC")
      expect(body).to include("2026-12-20 09:00:00 UTC")

      # Most recent run appears before the older run in the table
      newer_pos = body.index("<td>#{newer_failed_run.id}</td>")
      older_pos = body.index("<td>#{older_run.id}</td>")
      expect(newer_pos).to be_present
      expect(older_pos).to be_present
      expect(newer_pos).to be < older_pos
    end

    it "caps the recent source runs table at 50 rows" do
      base_time = Time.utc(2026, 12, 20, 0, 0, 0)
      55.times do |i|
        SourceRun.create!(
          source: "openrouter",
          status: "succeeded",
          rows_loaded: 1,
          started_at: base_time + i.minutes,
          finished_at: base_time + i.minutes + 1.second
        )
      end

      get monitoring_path

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.css(".runs-section tbody tr").size).to eq(50)
    end
  end
end
