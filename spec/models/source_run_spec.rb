require "rails_helper"

RSpec.describe SourceRun, type: :model do
  describe "PostgreSQL schema guarantees" do
    it "uses timestamptz for timestamp columns" do
      %w[started_at finished_at lease_expires_at created_at updated_at].each do |column_name|
        expect(described_class.columns_hash.fetch(column_name).sql_type).to eq("timestamp(6) with time zone")
      end
    end

    it "enforces valid statuses at the database level" do
      run = described_class.start!(source: "openrouter")

      expect {
        run.update_column(:status, "invalid")
      }.to raise_error(ActiveRecord::StatementInvalid, /source_runs_status_check/)
    end

    it "enforces status and finished_at consistency at the database level" do
      run = described_class.start!(source: "openrouter")

      expect {
        run.update_column(:status, "succeeded")
      }.to raise_error(ActiveRecord::StatementInvalid, /source_runs_status_finished_at_consistency_check/)
    end

    it "enforces non-negative rows_loaded at the database level" do
      run = described_class.start!(source: "openrouter")

      expect {
        run.update_column(:rows_loaded, -1)
      }.to raise_error(ActiveRecord::StatementInvalid, /source_runs_rows_loaded_non_negative_check/)
    end

    it "enforces finished_at >= started_at at the database level" do
      run = described_class.start!(source: "openrouter")

      expect {
        run.update_columns(status: "succeeded", finished_at: run.started_at - 1.minute)
      }.to raise_error(ActiveRecord::StatementInvalid, /source_runs_finished_after_started_check/)
    end

    it "allows only one running row per source at a time" do
      described_class.start!(source: "openrouter")

      expect {
        described_class.create!(source: "openrouter", status: "running", started_at: Time.current)
      }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it "allows concurrent running rows for different sources" do
      first = described_class.start!(source: "openrouter")
      second = described_class.start!(source: "openai_models")

      expect(first).to be_running
      expect(second).to be_running
    end
  end

  describe "validations" do
    it "rejects invalid statuses cleanly via Rails enum validation" do
      run = described_class.new(source: "openrouter", status: "bogus", started_at: Time.current)

      expect(run).not_to be_valid
      expect(run.errors[:status]).to be_present
    end

    it "requires finished_at to be blank when running and present when finished" do
      running_with_finish = described_class.new(
        source: "openrouter",
        status: "running",
        started_at: Time.current,
        finished_at: Time.current
      )
      expect(running_with_finish).not_to be_valid

      succeeded_without_finish = described_class.new(
        source: "openrouter",
        status: "succeeded",
        started_at: Time.current
      )
      expect(succeeded_without_finish).not_to be_valid
    end
  end

  describe ".start!" do
    it "reclaims an expired running row and starts a fresh run" do
      stale_run = described_class.create!(
        source: "openrouter",
        status: "running",
        started_at: 30.minutes.ago,
        lease_expires_at: 10.minutes.ago
      )

      new_run = described_class.start!(source: "openrouter")

      expect(stale_run.reload).to be_failed
      expect(stale_run.error_class).to eq("AbandonedRun")
      expect(stale_run.finished_at).to be_present
      expect(stale_run.lease_expires_at).to be_nil

      expect(new_run).to be_running
      expect(new_run.lease_expires_at).to be > new_run.started_at
    end

    it "does not reclaim a live run whose lease has not expired" do
      described_class.start!(source: "openrouter", lease_duration: 15.minutes)

      expect {
        described_class.start!(source: "openrouter")
      }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe ".reap_stale!" do
    it "marks expired running runs across sources as failed and leaves active and finished runs untouched" do
      stale_or = described_class.create!(
        source: "openrouter",
        status: "running",
        started_at: 30.minutes.ago,
        lease_expires_at: 5.minutes.ago
      )
      stale_aa = described_class.create!(
        source: "artificial_analysis",
        status: "running",
        started_at: 40.minutes.ago,
        lease_expires_at: 10.minutes.ago
      )
      live_run = described_class.start!(source: "other_source", lease_duration: 15.minutes)
      unleased_run = described_class.create!(
        source: "manual_source",
        status: "running",
        started_at: 1.hour.ago,
        lease_expires_at: nil
      )
      prior_failed = described_class.create!(
        source: "openrouter",
        status: "failed",
        started_at: 2.hours.ago,
        finished_at: 119.minutes.ago,
        error_class: "Ingestion::HttpError",
        error_message: "HTTP 502"
      )

      reaped_count = described_class.reap_stale!

      expect(reaped_count).to eq(2)
      [ stale_or, stale_aa ].each do |run|
        run.reload
        expect(run).to be_failed
        expect(run.error_class).to eq("AbandonedRun")
        expect(run.error_message).to eq("Lease expired before run completed")
        expect(run.finished_at).to be_present
        expect(run.lease_expires_at).to be_nil
      end

      expect(live_run.reload).to be_running
      expect(unleased_run.reload).to be_running
      expect(prior_failed.reload.error_class).to eq("Ingestion::HttpError")
      expect(described_class.reap_stale!).to eq(0)
    end

    it "can be scoped to a single source" do
      stale_or = described_class.create!(
        source: "openrouter",
        status: "running",
        started_at: 30.minutes.ago,
        lease_expires_at: 5.minutes.ago
      )
      stale_aa = described_class.create!(
        source: "artificial_analysis",
        status: "running",
        started_at: 30.minutes.ago,
        lease_expires_at: 5.minutes.ago
      )

      expect(described_class.reap_stale!(source: "openrouter")).to eq(1)
      expect(stale_or.reload).to be_failed
      expect(stale_aa.reload).to be_running
    end
  end

  describe "#mark_succeeded! and #mark_failed!" do
    it "transitions a running record to succeeded and allows a subsequent run" do
      run = described_class.start!(source: "openrouter")
      run.mark_succeeded!(rows_loaded: 12)

      expect(run.reload).to be_succeeded
      expect(run.rows_loaded).to eq(12)
      expect(run.finished_at).to be >= run.started_at
      expect(run.lease_expires_at).to be_nil

      next_run = described_class.start!(source: "openrouter")
      expect(next_run).to be_running
    end

    it "transitions a running record to failed and truncates overly long errors" do
      run = described_class.start!(source: "openrouter")
      long_error = "x" * (described_class::MAX_ERROR_MESSAGE_LENGTH + 500)

      run.mark_failed!(error_class: "Faraday::TimeoutError", error_message: long_error)

      expect(run.reload).to be_failed
      expect(run.error_class).to eq("Faraday::TimeoutError")
      expect(run.error_message.length).to eq(described_class::MAX_ERROR_MESSAGE_LENGTH)
      expect(run.finished_at).to be >= run.started_at
      expect(run.lease_expires_at).to be_nil
    end
  end

  describe "associations" do
    it "prevents deleting a source_run that still owns raw_payloads" do
      run = described_class.start!(source: "openrouter")
      RawPayload.capture!(source_run: run, raw_body: '{"data":[]}', http_status: 200)

      expect { run.destroy! }.to raise_error(ActiveRecord::DeleteRestrictionError)
    end
  end
end
