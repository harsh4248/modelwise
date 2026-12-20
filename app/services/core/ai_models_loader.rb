module Core
  class AiModelsLoader
    def self.call(crosswalk: Staging::TrackedModels.load, openrouter_payload: nil, aa_payload: nil)
      new(crosswalk: crosswalk, openrouter_payload: openrouter_payload, aa_payload: aa_payload).call
    end

    def initialize(crosswalk:, openrouter_payload: nil, aa_payload: nil)
      @crosswalk = crosswalk
      @openrouter_payload = openrouter_payload || latest_succeeded_payload("openrouter")
      @aa_payload = aa_payload || latest_succeeded_payload("artificial_analysis")
    end

    def call
      providers_by_slug = Provider.where(slug: @crosswalk.all.map(&:provider_slug).uniq).index_by(&:slug)
      or_by_id = @openrouter_payload ? StgOpenrouterModel.for_payload(@openrouter_payload).index_by(&:openrouter_id) : {}
      aa_by_slug = @aa_payload ? StgArtificialAnalysisModel.for_payload(@aa_payload).index_by(&:aa_slug) : {}

      loaded = 0

      @crosswalk.all.each do |entry|
        or_row = entry.openrouter_id ? or_by_id[entry.openrouter_id] : nil
        aa_row = entry.artificial_analysis_slug ? aa_by_slug[entry.artificial_analysis_slug] : nil
        next if or_row.nil? && aa_row.nil?

        provider = providers_by_slug.fetch(entry.provider_slug) do
          raise ActiveRecord::RecordNotFound, "Missing seeded Provider with slug='#{entry.provider_slug}'"
        end

        ai_model = AiModel.find_or_initialize_by(slug: entry.slug)
        ai_model.provider = provider
        ai_model.name = entry.name

        if or_row
          ai_model.api_identifier = or_row.canonical_slug.presence || or_row.openrouter_id
          ai_model.context_window = or_row.context_window
          ai_model.max_output_tokens = or_row.max_output_tokens
          ai_model.capabilities = or_row.capabilities
        end

        if aa_row
          ai_model.tokens_per_second = aa_row.tokens_per_second
          ai_model.time_to_first_token_ms = aa_row.time_to_first_token_ms
        end

        ai_model.last_synced_at = [ or_row&.fetched_at, aa_row&.fetched_at ].compact.max
        ai_model.save! if ai_model.new_record? || ai_model.changed?
        loaded += 1
      end

      loaded
    end

    private

    def latest_succeeded_payload(source)
      RawPayload.joins(:source_run)
        .where(source: source, source_runs: { status: "succeeded" })
        .latest_first
        .first
    end
  end
end
