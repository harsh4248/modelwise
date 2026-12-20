require "rails_helper"

RSpec.describe Pipeline::SyncJob do
  def create_succeeded_payload(source)
    run = SourceRun.start!(source: source)
    RawPayload.capture!(
      source_run: run,
      raw_body: '{"data":[]}',
      http_status: 200,
      fetched_at: Time.utc(2026, 12, 20, 12, 0, 0)
    )
    run.mark_succeeded!(rows_loaded: 1)
  end

  it "uses the pipeline queue" do
    expect(described_class.new.queue_name).to eq("pipeline")
  end

  it "configures single-concurrency execution via Solid Queue" do
    expect(described_class.concurrency_limit).to eq(1)
    expect(described_class.concurrency_duration).to eq(10.minutes)
    expect(described_class.new.concurrency_key).to eq("Pipeline::SyncJob/pipeline_sync")
  end

  describe "#perform" do
    it "delegates to Pipeline::Sync.call when both sources have succeeded payloads" do
      create_succeeded_payload("openrouter")
      create_succeeded_payload("artificial_analysis")

      sync_result = Pipeline::Sync::Result.new(
        staged_openrouter: 10,
        staged_artificial_analysis: 8,
        models_loaded: 10,
        prices_recorded: 2,
        tiers_closed: 0,
        prices_skipped_stale: 0,
        benchmarks_inserted: 15
      )
      allow(Pipeline::Sync).to receive(:call).and_return(sync_result)

      result = described_class.perform_now

      expect(Pipeline::Sync).to have_received(:call).once
      expect(result).to eq(sync_result)
    end

    it "skips cleanly without calling Pipeline::Sync when a required source has no succeeded payload yet" do
      create_succeeded_payload("openrouter")
      allow(Pipeline::Sync).to receive(:call)

      result = described_class.perform_now

      expect(result).to be_nil
      expect(Pipeline::Sync).not_to have_received(:call)
    end

    it "ignores failed runs when checking required sources" do
      create_succeeded_payload("openrouter")
      failed_run = SourceRun.start!(source: "artificial_analysis")
      RawPayload.capture!(
        source_run: failed_run,
        raw_body: "502 Bad Gateway",
        http_status: 502,
        fetched_at: Time.utc(2026, 12, 20, 12, 0, 0)
      )
      failed_run.mark_failed!(error_class: "Ingestion::HttpError", error_message: "HTTP 502")
      allow(Pipeline::Sync).to receive(:call)

      result = described_class.perform_now

      expect(result).to be_nil
      expect(Pipeline::Sync).not_to have_received(:call)
    end
  end
end
