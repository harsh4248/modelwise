namespace :ingest do
  desc "Fetch raw AI model catalog from OpenRouter into source_runs and raw_payloads"
  task openrouter: :environment do
    result = Ingestion::RawIngestor.call(source: Ingestion::Sources::Openrouter.new)

    case result.status
    when :succeeded
      models = result.raw_payload.payload.is_a?(Hash) ? result.raw_payload.payload["data"] : nil
      model_count = models.is_a?(Array) ? models.size : "n/a"
      puts "OpenRouter ingestion succeeded: run_id=#{result.source_run.id} http=#{result.raw_payload.http_status} hash=#{result.raw_payload.payload_hash[0, 12]} models=#{model_count}"
    when :skipped
      puts "OpenRouter ingestion skipped: another run is already in progress."
    when :failed
      puts "OpenRouter ingestion failed: run_id=#{result.source_run.id} error=#{result.source_run.error_class}: #{result.source_run.error_message}"
      exit(1)
    end
  end

  desc "Fetch raw AI model benchmarks, speed, and pricing from Artificial Analysis (free tier)"
  task artificial_analysis: :environment do
    result = Ingestion::RawIngestor.call(source: Ingestion::Sources::ArtificialAnalysis.new)

    case result.status
    when :succeeded
      payload = result.raw_payload.payload
      models = payload.is_a?(Hash) ? payload["data"] : nil
      model_count = models.is_a?(Array) ? models.size : "n/a"
      has_more = payload.is_a?(Hash) ? payload["has_more"] : nil
      puts "Artificial Analysis ingestion succeeded: run_id=#{result.source_run.id} http=#{result.raw_payload.http_status} hash=#{result.raw_payload.payload_hash[0, 12]} models=#{model_count} has_more=#{has_more.inspect}"
    when :skipped
      puts "Artificial Analysis ingestion skipped: another run is already in progress."
    when :failed
      puts "Artificial Analysis ingestion failed: run_id=#{result.source_run.id} error=#{result.source_run.error_class}: #{result.source_run.error_message}"
      exit(1)
    end
  end
end
