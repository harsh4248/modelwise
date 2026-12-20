namespace :pipeline do
  desc "Run Silver staging builders and Gold core loaders from the latest succeeded raw payloads"
  task sync: :environment do
    result = Pipeline::Sync.call

    puts "Pipeline sync completed:"
    puts "  Silver -> stg_openrouter_models: #{result.staged_openrouter} rows"
    puts "  Silver -> stg_artificial_analysis_models: #{result.staged_artificial_analysis} rows"
    puts "  Gold   -> ai_models loaded: #{result.models_loaded}"
    puts "  Gold   -> model_prices new rows: #{result.prices_recorded} (tiers_closed=#{result.tiers_closed}, skipped_stale=#{result.prices_skipped_stale})"
    puts "  Gold   -> benchmarks inserted: #{result.benchmarks_inserted}"
  end

  desc "Print Gold coverage summary across all tracked models"
  task coverage: :environment do
    crosswalk = Staging::TrackedModels.load
    models_by_slug = AiModel.includes(:provider, :model_prices, :benchmarks)
      .where(slug: crosswalk.all.map(&:slug))
      .index_by(&:slug)

    puts format("%-18s | %-10s | %-9s | %-15s | %-5s | %-15s | %-7s | %-8s | %-5s | %s",
      "SLUG", "PROVIDER", "CTX", "OR BASE ($/1M)", "TIERS", "AA BASE ($/1M)", "TOK/S", "TTFT(ms)", "BENCH", "LAST SYNCED (UTC)")
    puts "-" * 136

    crosswalk.all.each do |entry|
      model = models_by_slug[entry.slug]
      if model.nil?
        puts format("%-18s | %-10s | MISSING FROM ai_models", entry.slug, entry.provider_slug)
        next
      end

      open_prices = model.model_prices.select { |p| p.effective_to.nil? }
      or_base = open_prices.find { |p| p.source == "openrouter" && p.min_prompt_tokens == 0 }
      or_tiers = open_prices.count { |p| p.source == "openrouter" && p.min_prompt_tokens > 0 }
      aa_base = open_prices.find { |p| p.source == "artificial_analysis" && p.min_prompt_tokens == 0 }

      or_price_str = or_base ? "#{or_base.input_price_per_million.to_s('F')}/#{or_base.output_price_per_million.to_s('F')}" : "missing"
      aa_price_str = aa_base ? "#{aa_base.input_price_per_million.to_s('F')}/#{aa_base.output_price_per_million.to_s('F')}" : "missing"
      synced_str = model.last_synced_at ? model.last_synced_at.utc.strftime("%Y-%m-%d %H:%M") : "nil"

      puts format("%-18s | %-10s | %-9s | %-15s | %-5d | %-15s | %-7s | %-8s | %-5d | %s",
        model.slug,
        model.provider.slug,
        model.context_window || "nil",
        or_price_str,
        or_tiers,
        aa_price_str,
        model.tokens_per_second&.to_s("F") || "nil",
        model.time_to_first_token_ms || "nil",
        model.benchmarks.size,
        synced_str)
    end
  end
end
