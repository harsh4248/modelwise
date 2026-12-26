class MonitoringController < ApplicationController
  RECENT_RUNS_LIMIT = 50

  SourceSummary = Data.define(:source, :latest_run, :last_succeeded_at, :failed_last_24h)

  helper_method :format_utc, :format_duration

  def index
    @source_runs = SourceRun.recent.limit(RECENT_RUNS_LIMIT)
    @source_summaries = build_source_summaries
    @dq_report = DataQuality::Runner.call
    @gold_counts = {
      ai_models: AiModel.count,
      open_prices: ModelPrice.current.count,
      benchmarks: Benchmark.count
    }
  end

  private

  def build_source_summaries
    known_sources = Ingestion::FetchSourceJob::SOURCES.keys
    db_sources = SourceRun.distinct.order(:source).pluck(:source)
    sources = (known_sources + db_sources).uniq

    latest_by_source = SourceRun
      .select("DISTINCT ON (source) source_runs.*")
      .order(:source, started_at: :desc, id: :desc)
      .index_by(&:source)

    last_succeeded_by_source = SourceRun
      .where(status: "succeeded")
      .group(:source)
      .maximum(:finished_at)

    failed_24h_by_source = SourceRun
      .where(status: "failed")
      .where("started_at >= ?", 24.hours.ago)
      .group(:source)
      .count

    sources.map do |source|
      SourceSummary.new(
        source: source,
        latest_run: latest_by_source[source],
        last_succeeded_at: last_succeeded_by_source[source],
        failed_last_24h: failed_24h_by_source.fetch(source, 0)
      )
    end
  end

  def format_utc(timestamp)
    return "—" if timestamp.nil?

    timestamp.utc.strftime("%Y-%m-%d %H:%M:%S UTC")
  end

  def format_duration(run)
    return "in progress" if run.running?
    return "—" if run.started_at.nil? || run.finished_at.nil?

    seconds = (run.finished_at - run.started_at).round(1)
    "#{seconds}s"
  end
end
