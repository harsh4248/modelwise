require "rails_helper"

RSpec.describe RawPayload, type: :model do
  let(:source_run) { SourceRun.start!(source: "openrouter") }

  describe "PostgreSQL schema guarantees" do
    it "uses timestamptz for timestamp columns" do
      %w[fetched_at created_at].each do |column_name|
        expect(described_class.columns_hash.fetch(column_name).sql_type).to eq("timestamp(6) with time zone")
      end
    end

    it "omits updated_at because raw_payloads is append-only" do
      expect(described_class.column_names).not_to include("updated_at")
    end

    it "enforces source consistency with source_runs via composite foreign key" do
      raw_payload = described_class.new(
        source_run: source_run,
        source: "different_source",
        raw_body: '{"ok":true}',
        payload_hash: described_class.compute_hash('{"ok":true}'),
        fetched_at: Time.current
      )

      expect {
        raw_payload.save!(validate: false)
      }.to raise_error(ActiveRecord::InvalidForeignKey, /fk_raw_payloads_source_run_and_source/)
    end
  end

  describe ".capture!" do
    it "stores exact raw bytes, SHA-256 hash, and parsed jsonb for valid JSON" do
      raw_json = "{\n  \"models\": [{\"id\": \"gpt-4o\"}]\n}"

      record = described_class.capture!(
        source_run: source_run,
        raw_body: raw_json,
        endpoint: "/api/v1/models",
        content_type: "application/json",
        http_status: 200
      )

      expect(record.source).to eq("openrouter")
      expect(record.raw_body).to eq(raw_json)
      expect(record.payload_hash).to eq(Digest::SHA256.hexdigest(raw_json))
      expect(record.payload).to eq({ "models" => [ { "id" => "gpt-4o" } ] })
      expect(record.parse_error).to be_nil
      expect(record.http_status).to eq(200)
    end

    it "archives non-JSON error responses with null payload and parse_error" do
      html_body = "<html><body>502 Bad Gateway</body></html>"

      record = described_class.capture!(
        source_run: source_run,
        raw_body: html_body,
        content_type: "text/html",
        http_status: 502
      )

      expect(record.raw_body).to eq(html_body)
      expect(record.payload_hash).to eq(Digest::SHA256.hexdigest(html_body))
      expect(record.payload).to be_nil
      expect(record.parse_error).to be_present
      expect(record.http_status).to eq(502)
    end

    it "archives empty responses (e.g. HTTP 204) cleanly" do
      record = described_class.capture!(
        source_run: source_run,
        raw_body: "",
        http_status: 204
      )

      expect(record.raw_body).to eq("")
      expect(record.payload_hash).to eq(Digest::SHA256.hexdigest(""))
      expect(record.payload).to be_nil
      expect(record.parse_error).to be_nil
    end

    it "archives JSON containing NUL bytes without crashing PostgreSQL jsonb" do
      nul_json = '{"text":"hello\\u0000world"}'

      record = described_class.capture!(
        source_run: source_run,
        raw_body: nul_json,
        content_type: "application/json",
        http_status: 200
      )

      expect(record.raw_body).to eq(nul_json)
      expect(record.payload).to be_nil
      expect(record.parse_error).to match(/NUL byte/)
    end
  end

  describe "immutability" do
    it "marks persisted records read-only to prevent in-place edits or deletes" do
      record = described_class.capture!(source_run: source_run, raw_body: '{"ok":true}', http_status: 200)

      expect(record).to be_readonly
      expect { record.update!(endpoint: "/changed") }.to raise_error(ActiveRecord::ReadOnlyRecord)
      expect { record.destroy! }.to raise_error(ActiveRecord::ReadOnlyRecord)
    end
  end

  describe "validations" do
    it "rejects mismatched source with a friendly Rails validation error" do
      record = described_class.new(
        source_run: source_run,
        source: "other_source",
        raw_body: "{}",
        fetched_at: Time.current
      )

      expect(record).not_to be_valid
      expect(record.errors[:source]).to include("must match source_run source")
    end
  end
end
