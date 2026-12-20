module Pipeline
  class Sync
    Result = Data.define(
      :staged_openrouter,
      :staged_artificial_analysis,
      :models_loaded,
      :prices_recorded,
      :tiers_closed,
      :prices_skipped_stale,
      :benchmarks_inserted
    )

    def self.call(crosswalk: Staging::TrackedModels.load, openrouter_payload: nil, aa_payload: nil)
      new(crosswalk: crosswalk, openrouter_payload: openrouter_payload, aa_payload: aa_payload).call
    end

    def initialize(crosswalk:, openrouter_payload: nil, aa_payload: nil)
      @crosswalk = crosswalk
      @openrouter_payload = openrouter_payload
      @aa_payload = aa_payload
    end

    def call
      staged_or = Staging::OpenrouterBuilder.call(raw_payload: @openrouter_payload)
      staged_aa = Staging::ArtificialAnalysisBuilder.call(raw_payload: @aa_payload)

      models_loaded = Core::AiModelsLoader.call(
        crosswalk: @crosswalk,
        openrouter_payload: @openrouter_payload,
        aa_payload: @aa_payload
      )

      price_result = Core::ModelPricesLoader.call(
        crosswalk: @crosswalk,
        openrouter_payload: @openrouter_payload,
        aa_payload: @aa_payload
      )

      benchmarks_inserted = Core::BenchmarksLoader.call(
        crosswalk: @crosswalk,
        aa_payload: @aa_payload
      )

      Result.new(
        staged_openrouter: staged_or,
        staged_artificial_analysis: staged_aa,
        models_loaded: models_loaded,
        prices_recorded: price_result.recorded,
        tiers_closed: price_result.closed_tiers,
        prices_skipped_stale: price_result.skipped_stale,
        benchmarks_inserted: benchmarks_inserted
      )
    end
  end
end
