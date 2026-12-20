require "rails_helper"

RSpec.describe Ingestion::FetchSourceJob do
  include ActiveJob::TestHelper

  around do |example|
    clear_enqueued_jobs
    clear_performed_jobs
    example.run
    clear_enqueued_jobs
    clear_performed_jobs
  end

  def stub_http(base_url:, &block)
    connection = Faraday.new(url: base_url) do |conn|
      conn.adapter(:test, &block)
    end
    allow(Ingestion::HttpClient).to receive(:build).and_return(connection)
  end

  it "uses the ingestion queue" do
    expect(described_class.new.queue_name).to eq("ingestion")
  end

  describe "#perform" do
    it "archives OpenRouter data and enqueues Pipeline::SyncJob on success" do
      stub_http(base_url: Ingestion::Sources::Openrouter::BASE_URL) do |stub|
        stub.get("/api/v1/models") do
          [ 200, { "Content-Type" => "application/json" }, '{"data":[]}' ]
        end
      end

      expect {
        described_class.perform_now("openrouter")
      }.to have_enqueued_job(Pipeline::SyncJob).on_queue("pipeline")

      run = SourceRun.for_source("openrouter").recent.first
      expect(run).to be_succeeded
    end

    it "skips cleanly without retrying or enqueuing Pipeline::SyncJob when a lock is held" do
      SourceRun.start!(source: "openrouter")

      expect {
        described_class.perform_now("openrouter")
      }.not_to have_enqueued_job

      expect(SourceRun.for_source("openrouter").count).to eq(1)
    end

    it "schedules a retry on Faraday network timeouts without enqueuing Pipeline::SyncJob" do
      stub_http(base_url: Ingestion::Sources::Openrouter::BASE_URL) do |stub|
        stub.get("/api/v1/models") do
          raise Faraday::TimeoutError, "timeout calling https://example.com?api_key=topsecret"
        end
      end

      described_class.perform_now("openrouter")

      expect(enqueued_jobs.size).to eq(1)
      expect(enqueued_jobs.first["job_class"]).to eq("Ingestion::FetchSourceJob")
      expect(enqueued_jobs.first["arguments"]).to eq([ "openrouter" ])
      expect(enqueued_jobs.first["scheduled_at"]).to be_present
      expect(Pipeline::SyncJob).not_to have_been_enqueued

      run = SourceRun.for_source("openrouter").recent.first
      expect(run).to be_failed
      expect(run.error_class).to eq("Faraday::TimeoutError")
      expect(run.error_message).not_to include("topsecret")
    end

    it "schedules a retry on HTTP 429 rate-limit responses" do
      stub_http(base_url: Ingestion::Sources::Openrouter::BASE_URL) do |stub|
        stub.get("/api/v1/models") do
          [ 429, { "Content-Type" => "application/json" }, '{"error":"rate limited"}' ]
        end
      end

      described_class.perform_now("openrouter")

      expect(enqueued_jobs.size).to eq(1)
      expect(enqueued_jobs.first["job_class"]).to eq("Ingestion::FetchSourceJob")
      expect(Pipeline::SyncJob).not_to have_been_enqueued
    end

    it "schedules a retry on HTTP 503 server errors" do
      stub_http(base_url: Ingestion::Sources::Openrouter::BASE_URL) do |stub|
        stub.get("/api/v1/models") do
          [ 503, { "Content-Type" => "text/html" }, "<html>Service Unavailable</html>" ]
        end
      end

      described_class.perform_now("openrouter")

      expect(enqueued_jobs.size).to eq(1)
      expect(enqueued_jobs.first["job_class"]).to eq("Ingestion::FetchSourceJob")
      expect(Pipeline::SyncJob).not_to have_been_enqueued
    end

    it "does not retry and does not enqueue SyncJob on HTTP 401 unauthorized" do
      stub_http(base_url: Ingestion::Sources::Openrouter::BASE_URL) do |stub|
        stub.get("/api/v1/models") do
          [ 401, { "Content-Type" => "application/json" }, '{"error":"unauthorized"}' ]
        end
      end

      expect {
        described_class.perform_now("openrouter")
      }.not_to have_enqueued_job

      run = SourceRun.for_source("openrouter").recent.first
      expect(run).to be_failed
      expect(run.error_class).to eq("Ingestion::HttpError")
    end

    it "does not retry and does not enqueue SyncJob on malformed JSON parse errors" do
      stub_http(base_url: Ingestion::Sources::Openrouter::BASE_URL) do |stub|
        stub.get("/api/v1/models") do
          [ 200, { "Content-Type" => "application/json" }, '{"data":[' ]
        end
      end

      expect {
        described_class.perform_now("openrouter")
      }.not_to have_enqueued_job

      run = SourceRun.for_source("openrouter").recent.first
      expect(run).to be_failed
      expect(run.error_class).to eq("Ingestion::ParseError")
    end

    it "does not retry when ARTIFICIAL_ANALYSIS_API is missing" do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("ARTIFICIAL_ANALYSIS_API").and_return(nil)

      expect {
        described_class.perform_now("artificial_analysis")
      }.not_to have_enqueued_job

      run = SourceRun.for_source("artificial_analysis").recent.first
      expect(run).to be_failed
      expect(run.error_class).to eq("ArgumentError")
    end

    it "raises ArgumentError immediately for an unknown source name" do
      expect {
        described_class.perform_now("unknown_source")
      }.to raise_error(ArgumentError, /Unknown ingestion source/)

      expect(SourceRun.count).to eq(0)
    end
  end
end
