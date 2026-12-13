require "rails_helper"

RSpec.describe Ingestion::RawIngestor do
  let(:source) { Ingestion::Sources::Openrouter.new }

  def stubbed_connection(&block)
    Faraday.new(url: source.base_url) do |conn|
      conn.adapter(:test, &block)
    end
  end

  describe ".call" do
    it "archives a valid JSON response and marks the source_run succeeded" do
      body = '{"data":[{"id":"openai/gpt-4o","context_length":128000}]}'
      conn = stubbed_connection do |stub|
        stub.get("/api/v1/models") do
          [ 200, { "Content-Type" => "application/json" }, body ]
        end
      end

      result = described_class.call(source: source, connection: conn)

      expect(result.status).to eq(:succeeded)
      expect(result.source_run).to be_succeeded
      expect(result.source_run.rows_loaded).to eq(1)
      expect(result.raw_payload.source).to eq("openrouter")
      expect(result.raw_payload.endpoint).to eq("/api/v1/models")
      expect(result.raw_payload.http_status).to eq(200)
      expect(result.raw_payload.raw_body).to eq(body)
      expect(result.raw_payload.payload).to eq({ "data" => [ { "id" => "openai/gpt-4o", "context_length" => 128_000 } ] })
      expect(result.raw_payload.payload_hash).to eq(Digest::SHA256.hexdigest(body))
    end

    it "archives non-2xx HTML error responses for forensics and marks the run failed" do
      html_body = "<html><body>502 Bad Gateway</body></html>"
      conn = stubbed_connection do |stub|
        stub.get("/api/v1/models") do
          [ 502, { "Content-Type" => "text/html" }, html_body ]
        end
      end

      result = described_class.call(source: source, connection: conn)

      expect(result.status).to eq(:failed)
      expect(result.source_run).to be_failed
      expect(result.source_run.error_class).to eq("Ingestion::HttpError")
      expect(result.source_run.error_message).to include("502")
      expect(result.raw_payload).to be_persisted
      expect(result.raw_payload.raw_body).to eq(html_body)
      expect(result.raw_payload.payload).to be_nil
      expect(result.raw_payload.http_status).to eq(502)
    end

    it "archives malformed 200 JSON with parse_error and marks the run failed" do
      broken_json = '{"data": ['
      conn = stubbed_connection do |stub|
        stub.get("/api/v1/models") do
          [ 200, { "Content-Type" => "application/json" }, broken_json ]
        end
      end

      result = described_class.call(source: source, connection: conn)

      expect(result.status).to eq(:failed)
      expect(result.source_run).to be_failed
      expect(result.source_run.error_class).to eq("Ingestion::ParseError")
      expect(result.raw_payload).to be_persisted
      expect(result.raw_payload.raw_body).to eq(broken_json)
      expect(result.raw_payload.payload).to be_nil
      expect(result.raw_payload.parse_error).to be_present
    end

    it "marks the run failed and scrubs query secrets on network errors" do
      conn = stubbed_connection do |stub|
        stub.get("/api/v1/models") do
          raise Faraday::TimeoutError, "timeout calling https://example.com/api?api_key=supersecret123"
        end
      end

      result = described_class.call(source: source, connection: conn)

      expect(result.status).to eq(:failed)
      expect(result.source_run).to be_failed
      expect(result.source_run.error_class).to eq("Faraday::TimeoutError")
      expect(result.source_run.error_message).not_to include("supersecret123")
      expect(result.source_run.error_message).to include("?[FILTERED]")
      expect(result.raw_payload).to be_nil
    end

    it "skips cleanly when another live run for the same source is already running" do
      SourceRun.start!(source: "openrouter")
      conn = stubbed_connection

      result = described_class.call(source: source, connection: conn)

      expect(result.status).to eq(:skipped)
      expect(result.source_run).to be_nil
      expect(result.raw_payload).to be_nil
    end

    it "strips query strings before storing endpoint in raw_payloads" do
      source_with_query = Struct.new(:name, :base_url, :path, :headers).new(
        "test_source",
        "https://example.com",
        "/v1/models?api_key=secret_value",
        {}
      )
      conn = Faraday.new(url: source_with_query.base_url) do |c|
        c.adapter(:test) do |stub|
          stub.get("/v1/models?api_key=secret_value") do
            [ 200, { "Content-Type" => "application/json" }, '{"ok":true}' ]
          end
        end
      end

      result = described_class.call(source: source_with_query, connection: conn)

      expect(result.status).to eq(:succeeded)
      expect(result.raw_payload.endpoint).to eq("/v1/models")
    end
  end
end
