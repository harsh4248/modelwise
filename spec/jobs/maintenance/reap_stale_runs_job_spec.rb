require "rails_helper"

RSpec.describe Maintenance::ReapStaleRunsJob do
  it "uses the maintenance queue" do
    expect(described_class.new.queue_name).to eq("maintenance")
  end

  describe "#perform" do
    it "reaps expired running source_runs and returns the reaped count" do
      stale = SourceRun.create!(
        source: "openrouter",
        status: "running",
        started_at: 30.minutes.ago,
        lease_expires_at: 5.minutes.ago
      )
      live = SourceRun.start!(source: "artificial_analysis", lease_duration: 15.minutes)

      reaped_count = described_class.perform_now

      expect(reaped_count).to eq(1)
      expect(stale.reload).to be_failed
      expect(stale.error_class).to eq("AbandonedRun")
      expect(live.reload).to be_running
    end

    it "returns 0 when no stale runs exist" do
      expect(described_class.perform_now).to eq(0)
    end
  end
end
