require "bigdecimal"

module Core
  class BenchmarksLoader
    UNIQUE_INDEX = :index_benchmarks_unique_observation
    SOURCE = "artificial_analysis"
    UNIT = "score"

    CATEGORY_MAP = {
      "artificial_analysis_intelligence_index" => "general",
      "artificial_analysis_coding_index" => "coding",
      "artificial_analysis_engineering_index" => "coding",
      "artificial_analysis_agentic_index" => "agentic",
      "artificial_analysis_economics_index" => "domain",
      "artificial_analysis_finance_and_accounting_index" => "domain",
      "artificial_analysis_healthcare_and_medical_index" => "domain",
      "artificial_analysis_legal_index" => "domain",
      "artificial_analysis_strategy_and_ops_index" => "domain"
    }.freeze

    def self.call(crosswalk: Staging::TrackedModels.load, aa_payload: nil)
      new(crosswalk: crosswalk, aa_payload: aa_payload).call
    end

    def initialize(crosswalk:, aa_payload: nil)
      @crosswalk = crosswalk
      @aa_payload = aa_payload || latest_succeeded_payload
    end

    def call
      return 0 if @aa_payload.nil?

      entries_by_slug = @crosswalk.all.index_by(&:slug)
      models_by_slug = AiModel.where(slug: entries_by_slug.keys).index_by(&:slug)
      aa_by_slug = StgArtificialAnalysisModel.for_payload(@aa_payload).index_by(&:aa_slug)

      records = []

      @crosswalk.all.each do |entry|
        ai_model = models_by_slug[entry.slug]
        aa_row = entry.artificial_analysis_slug ? aa_by_slug[entry.artificial_analysis_slug] : nil
        next if ai_model.nil? || aa_row.nil?

        measured_at = aa_row.fetched_at.utc.to_date

        aa_row.evaluations.each do |metric_name, raw_score|
          score = parse_score(raw_score)
          next if score.nil?

          records << {
            ai_model_id: ai_model.id,
            source_run_id: aa_row.source_run_id,
            raw_payload_id: aa_row.raw_payload_id,
            name: metric_name.to_s.strip.downcase,
            category: CATEGORY_MAP[metric_name],
            score: score,
            unit: UNIT,
            source: SOURCE,
            measured_at: measured_at,
            is_self_reported: false
          }
        end
      end

      return 0 if records.empty?

      inserted = Benchmark.insert_all(records, unique_by: UNIQUE_INDEX)
      inserted.length
    end

    private

    def parse_score(raw_score)
      return nil if raw_score.nil?

      decimal = BigDecimal(raw_score.to_s.strip)
      decimal.negative? ? nil : decimal.round(4)
    rescue ArgumentError, TypeError
      nil
    end

    def latest_succeeded_payload
      RawPayload.joins(:source_run)
        .where(source: SOURCE, source_runs: { status: "succeeded" })
        .latest_first
        .first
    end
  end
end
