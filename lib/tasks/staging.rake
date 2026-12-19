namespace :staging do
  desc "Verify every model in config/tracked_models.yml resolves in the latest succeeded raw payloads"
  task verify_crosswalk: :environment do
    crosswalk = Staging::TrackedModels.load

    or_payload = RawPayload.joins(:source_run)
      .where(source: "openrouter", source_runs: { status: "succeeded" })
      .latest_first
      .first

    aa_payload = RawPayload.joins(:source_run)
      .where(source: "artificial_analysis", source_runs: { status: "succeeded" })
      .latest_first
      .first

    abort "Missing succeeded openrouter raw_payload. Run `bin/rails ingest:openrouter` first." if or_payload&.payload.nil?
    abort "Missing succeeded artificial_analysis raw_payload. Run `bin/rails ingest:artificial_analysis` first." if aa_payload&.payload.nil?

    or_ids = Array(or_payload.payload["data"]).to_set { |m| m["id"] }
    aa_slugs = Array(aa_payload.payload["data"]).to_set { |m| m["slug"] }

    missing = []

    crosswalk.all.each do |entry|
      or_ok = entry.openrouter_id.nil? || or_ids.include?(entry.openrouter_id)
      aa_ok = entry.artificial_analysis_slug.nil? || aa_slugs.include?(entry.artificial_analysis_slug)

      missing << "#{entry.slug} (missing openrouter_id=#{entry.openrouter_id})" unless or_ok
      missing << "#{entry.slug} (missing artificial_analysis_slug=#{entry.artificial_analysis_slug})" unless aa_ok

      puts format("%-20s | provider=%-10s | OR=%-4s | AA=%-4s",
        entry.slug, entry.provider_slug, or_ok ? "OK" : "MISS", aa_ok ? "OK" : "MISS")
    end

    if missing.any?
      abort "\nCrosswalk verification FAILED:\n  - #{missing.join("\n  - ")}"
    else
      puts "\nCrosswalk verified: #{crosswalk.all.size}/#{crosswalk.all.size} tracked models resolved cleanly."
    end
  end

  desc "Stage the latest succeeded OpenRouter raw payload into stg_openrouter_models"
  task openrouter: :environment do
    count = Staging::OpenrouterBuilder.call
    puts "Staged #{count} OpenRouter models into stg_openrouter_models."
  end

  desc "Stage the latest succeeded Artificial Analysis raw payload into stg_artificial_analysis_models"
  task artificial_analysis: :environment do
    count = Staging::ArtificialAnalysisBuilder.call
    puts "Staged #{count} Artificial Analysis models into stg_artificial_analysis_models."
  end
end
