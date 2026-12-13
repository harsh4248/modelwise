require "rails_helper"

RSpec.describe Ingestion::Sources::ArtificialAnalysis do
  describe "#headers" do
    it "includes the x-api-key header when configured" do
      source = described_class.new(api_key: "test-key-123")

      expect(source.headers).to eq(
        "Accept" => "application/json",
        "x-api-key" => "test-key-123"
      )
    end

    it "raises a clear error when ARTIFICIAL_ANALYSIS_API is missing" do
      source = described_class.new(api_key: "")

      expect { source.headers }.to raise_error(ArgumentError, /ARTIFICIAL_ANALYSIS_API/)
    end
  end

  describe "integration with Ingestion::RawIngestor" do
    it "fetches the free language models endpoint and archives the response" do
      source = described_class.new(api_key: "test-key-123")
      body = '{"tier":"free","data":[{"slug":"gpt-4o","evaluations":{"artificial_analysis_intelligence_index":65.2}}],"has_more":false}'
      conn = Faraday.new(url: source.base_url) do |f|
        f.adapter(:test) do |stub|
          stub.get("/api/v2/language/models/free") do
            [ 200, { "Content-Type" => "application/json" }, body ]
          end
        end
      end

      result = Ingestion::RawIngestor.call(source: source, connection: conn)

      expect(result.status).to eq(:succeeded)
      expect(result.source_run.source).to eq("artificial_analysis")
      expect(result.raw_payload.endpoint).to eq("/api/v2/language/models/free")
      expect(result.raw_payload.http_status).to eq(200)
      expect(result.raw_payload.payload["data"].first["slug"]).to eq("gpt-4o")
    end

    it "marks the source_run failed cleanly when the API key is missing" do
      source = described_class.new(api_key: nil)

      result = Ingestion::RawIngestor.call(source: source)

      expect(result.status).to eq(:failed)
      expect(result.source_run).to be_failed
      expect(result.source_run.error_class).to eq("ArgumentError")
      expect(result.source_run.error_message).to include("ARTIFICIAL_ANALYSIS_API")
      expect(result.raw_payload).to be_nil
    end
  end
end
