require "rails_helper"

RSpec.describe "Monitoring", type: :request do
  describe "GET /monitoring" do
    it "renders successfully when no runs or Gold records exist" do
      get monitoring_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Modelwise Pipeline Monitoring")
      expect(response.body).to include("No ingestion runs recorded yet")
      expect(response.body).to include("openrouter")
      expect(response.body).to include("artificial_analysis")
    end

    it "also serves the monitoring page at the root path" do
      get root_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Modelwise Pipeline Monitoring")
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
      expect(response.body.scan("<tr>").size).to eq(51) # 1 header row + 50 body rows
    end
  end
end
