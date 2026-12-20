module Core
  class ModelPricesLoader
    Result = Data.define(:recorded, :closed_tiers, :skipped_stale)

    def self.call(crosswalk: Staging::TrackedModels.load, openrouter_payload: nil, aa_payload: nil)
      new(crosswalk: crosswalk, openrouter_payload: openrouter_payload, aa_payload: aa_payload).call
    end

    def initialize(crosswalk:, openrouter_payload: nil, aa_payload: nil)
      @crosswalk = crosswalk
      @openrouter_payload = openrouter_payload || latest_succeeded_payload("openrouter")
      @aa_payload = aa_payload || latest_succeeded_payload("artificial_analysis")
    end

    def call
      entries_by_slug = @crosswalk.all.index_by(&:slug)
      models = AiModel.where(slug: entries_by_slug.keys).order(:id).to_a

      or_by_id = if @openrouter_payload
        StgOpenrouterModel.for_payload(@openrouter_payload).includes(:source_run, :raw_payload).index_by(&:openrouter_id)
      else
        {}
      end

      aa_by_slug = if @aa_payload
        StgArtificialAnalysisModel.for_payload(@aa_payload).includes(:source_run, :raw_payload).index_by(&:aa_slug)
      else
        {}
      end

      recorded = 0
      closed_tiers = 0
      skipped_stale = 0

      models.each do |ai_model|
        entry = entries_by_slug.fetch(ai_model.slug)

        if entry.openrouter_id && (or_row = or_by_id[entry.openrouter_id])
          counts = sync_openrouter_prices(ai_model, or_row)
          recorded += counts[:recorded]
          closed_tiers += counts[:closed_tiers]
          skipped_stale += counts[:skipped_stale]
        end

        if entry.artificial_analysis_slug && (aa_row = aa_by_slug[entry.artificial_analysis_slug])
          counts = sync_aa_prices(ai_model, aa_row)
          recorded += counts[:recorded]
          skipped_stale += counts[:skipped_stale]
        end
      end

      Result.new(recorded: recorded, closed_tiers: closed_tiers, skipped_stale: skipped_stale)
    end

    private

    def sync_openrouter_prices(ai_model, or_row)
      counts = { recorded: 0, closed_tiers: 0, skipped_stale: 0 }
      return counts if or_row.input_price_per_million.nil? || or_row.output_price_per_million.nil?

      tiers = [
        {
          min_prompt_tokens: 0,
          input: or_row.input_price_per_million,
          output: or_row.output_price_per_million,
          cached_input: or_row.cached_input_price_per_million,
          cache_write: or_row.cache_write_price_per_million
        }
      ]

      Array(or_row.pricing_tiers).each do |tier|
        tiers << {
          min_prompt_tokens: tier.fetch("min_prompt_tokens"),
          input: tier.fetch("input_price_per_million"),
          output: tier.fetch("output_price_per_million"),
          cached_input: tier["cached_input_price_per_million"],
          cache_write: tier["cache_write_price_per_million"]
        }
      end

      tiers.each do |tier|
        before_count = ModelPrice.count
        ModelPrice.record_price!(
          ai_model: ai_model,
          source: "openrouter",
          min_prompt_tokens: tier[:min_prompt_tokens],
          input_price_per_million: tier[:input],
          output_price_per_million: tier[:output],
          cached_input_price_per_million: tier[:cached_input],
          cache_write_price_per_million: tier[:cache_write],
          effective_at: or_row.fetched_at,
          source_run: or_row.source_run,
          raw_payload: or_row.raw_payload
        )
        counts[:recorded] += 1 if ModelPrice.count > before_count
      rescue ModelPrice::StalePriceError
        counts[:skipped_stale] += 1
      end

      active_thresholds = tiers.map { |t| t[:min_prompt_tokens] }
      counts[:closed_tiers] += close_removed_tiers(
        ai_model: ai_model,
        source: "openrouter",
        active_thresholds: active_thresholds,
        effective_at: or_row.fetched_at
      )

      counts
    end

    def sync_aa_prices(ai_model, aa_row)
      counts = { recorded: 0, skipped_stale: 0 }
      return counts if aa_row.input_price_per_million.nil? || aa_row.output_price_per_million.nil?

      before_count = ModelPrice.count
      ModelPrice.record_price!(
        ai_model: ai_model,
        source: "artificial_analysis",
        min_prompt_tokens: 0,
        input_price_per_million: aa_row.input_price_per_million,
        output_price_per_million: aa_row.output_price_per_million,
        cached_input_price_per_million: aa_row.cached_input_price_per_million,
        cache_write_price_per_million: aa_row.cache_write_price_per_million,
        effective_at: aa_row.fetched_at,
        source_run: aa_row.source_run,
        raw_payload: aa_row.raw_payload
      )
      counts[:recorded] += 1 if ModelPrice.count > before_count
      counts
    rescue ModelPrice::StalePriceError
      counts[:skipped_stale] += 1
      counts
    end

    def close_removed_tiers(ai_model:, source:, active_thresholds:, effective_at:)
      closed = 0

      ai_model.with_lock("FOR NO KEY UPDATE") do
        removed = ModelPrice.where(ai_model_id: ai_model.id, source: source)
          .current
          .where.not(min_prompt_tokens: active_thresholds)
          .where("effective_from < ?", effective_at)

        removed.find_each do |price_row|
          price_row.update!(effective_to: effective_at)
          closed += 1
        end
      end

      closed
    end

    def latest_succeeded_payload(source)
      RawPayload.joins(:source_run)
        .where(source: source, source_runs: { status: "succeeded" })
        .latest_first
        .first
    end
  end
end
