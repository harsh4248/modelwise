require "bigdecimal"

module DataQuality
  class Runner
    SOURCES = %w[openrouter artificial_analysis].freeze

    FRESHNESS_THRESHOLDS = {
      "openrouter" => { warn: 12.hours, fail: 24.hours },
      "artificial_analysis" => { warn: 24.hours, fail: 48.hours }
    }.freeze

    REQUIRED_KEY_PATHS = {
      "openrouter" => [
        %w[id],
        %w[name],
        %w[context_length],
        %w[pricing],
        %w[pricing prompt],
        %w[pricing completion]
      ],
      "artificial_analysis" => [
        %w[slug],
        %w[name],
        %w[pricing],
        %w[pricing price_1m_input_tokens],
        %w[pricing price_1m_output_tokens],
        %w[performance_v3],
        %w[performance_v3 mean_output_tokens_per_second],
        %w[performance_v3 mean_time_to_first_token_seconds],
        %w[evaluations]
      ]
    }.freeze

    SCHEMA_PRESENCE_WARN_THRESHOLD = 0.90
    PRICE_DISCREPANCY_THRESHOLD = BigDecimal("0.20")

    STATUS_SEVERITY = {
      pass: 0,
      warn: 1,
      fail: 2
    }.freeze

    CheckResult = Data.define(:name, :source, :status, :summary, :details)
    Report = Data.define(:status, :checked_at, :checks)

    def self.call(now: Time.current, crosswalk: Staging::TrackedModels.load)
      new(now: now, crosswalk: crosswalk).call
    end

    def initialize(now: Time.current, crosswalk: Staging::TrackedModels.load)
      @now = now
      @crosswalk = crosswalk
    end

    def call
      checks = [
        *SOURCES.map { |source| check_freshness(source) },
        *SOURCES.map { |source| check_schema_drift(source) },
        check_crosswalk_coverage,
        check_price_discrepancy
      ]

      overall_status = checks.max_by { |c| STATUS_SEVERITY.fetch(c.status) }&.status || :pass
      Report.new(status: overall_status, checked_at: @now, checks: checks)
    end

    private

    def latest_succeeded_payloads
      @latest_succeeded_payloads ||= RawPayload
        .select(
          "DISTINCT ON (raw_payloads.source) " \
          "raw_payloads.id, raw_payloads.source, raw_payloads.source_run_id, " \
          "raw_payloads.fetched_at, raw_payloads.payload"
        )
        .joins(:source_run)
        .where(source: SOURCES, source_runs: { status: "succeeded" })
        .order("raw_payloads.source, raw_payloads.fetched_at DESC, raw_payloads.id DESC")
        .index_by(&:source)
    end

    def check_freshness(source)
      payload = latest_succeeded_payloads[source]
      thresholds = FRESHNESS_THRESHOLDS.fetch(source)
      warn_hours = (thresholds[:warn] / 1.hour).to_i
      fail_hours = (thresholds[:fail] / 1.hour).to_i

      if payload.nil?
        return CheckResult.new(
          name: "freshness",
          source: source,
          status: :fail,
          summary: "No succeeded snapshot found",
          details: [ "Expected a succeeded snapshot within #{fail_hours}h" ]
        )
      end

      age_seconds = [ @now - payload.fetched_at, 0 ].max
      age_hours = (age_seconds / 3600.0).round(1)

      status = if age_seconds > thresholds[:fail]
        :fail
      elsif age_seconds > thresholds[:warn]
        :warn
      else
        :pass
      end

      CheckResult.new(
        name: "freshness",
        source: source,
        status: status,
        summary: "Last succeeded #{age_hours}h ago (warn > #{warn_hours}h, fail > #{fail_hours}h)",
        details: [ "Latest snapshot fetched at #{payload.fetched_at.utc.strftime('%Y-%m-%d %H:%M:%S UTC')} (raw_payload ##{payload.id})" ]
      )
    end

    def check_schema_drift(source)
      payload = latest_succeeded_payloads[source]

      if payload.nil?
        return CheckResult.new(
          name: "schema_drift",
          source: source,
          status: :fail,
          summary: "No succeeded payload available to inspect",
          details: []
        )
      end

      data = payload.payload.is_a?(Hash) ? payload.payload["data"] : nil
      rows = data.is_a?(Array) ? data.select { |row| row.is_a?(Hash) } : []

      if rows.empty?
        return CheckResult.new(
          name: "schema_drift",
          source: source,
          status: :fail,
          summary: "Payload ##{payload.id} is missing a non-empty 'data' array",
          details: []
        )
      end

      required_paths = REQUIRED_KEY_PATHS.fetch(source)
      missing_paths = []
      degraded_details = []

      required_paths.each do |path|
        present_count, eligible_count = measure_key_path(rows, path)
        key_label = path.join(".")

        if eligible_count.zero? || present_count.zero?
          missing_paths << key_label
        else
          ratio = present_count.to_f / eligible_count
          if ratio < SCHEMA_PRESENCE_WARN_THRESHOLD
            pct = (ratio * 100.0).round(1)
            degraded_details << "#{key_label} present in #{pct}% (#{present_count}/#{eligible_count})"
          end
        end
      end

      if missing_paths.any?
        CheckResult.new(
          name: "schema_drift",
          source: source,
          status: :fail,
          summary: "Missing required keys: #{missing_paths.join(', ')}",
          details: [ "Checked #{rows.size} rows in raw_payload ##{payload.id}", *degraded_details ]
        )
      elsif degraded_details.any?
        threshold_pct = (SCHEMA_PRESENCE_WARN_THRESHOLD * 100).to_i
        CheckResult.new(
          name: "schema_drift",
          source: source,
          status: :warn,
          summary: "#{degraded_details.size} key(s) below #{threshold_pct}% presence across #{rows.size} rows",
          details: degraded_details
        )
      else
        CheckResult.new(
          name: "schema_drift",
          source: source,
          status: :pass,
          summary: "All #{required_paths.size} required key paths >= #{(SCHEMA_PRESENCE_WARN_THRESHOLD * 100).to_i}% present across #{rows.size} rows",
          details: []
        )
      end
    end

    def check_crosswalk_coverage
      entries = @crosswalk.all
      slugs = entries.map(&:slug)
      models_by_slug = AiModel.where(slug: slugs).index_by(&:slug)
      model_ids = models_by_slug.values.map(&:id)

      priced_model_ids = ModelPrice.current
        .where(ai_model_id: model_ids, source: ModelPrice::PRIMARY_SOURCE, min_prompt_tokens: 0)
        .distinct
        .pluck(:ai_model_id)
        .to_set

      benchmarked_model_ids = Benchmark
        .where(ai_model_id: model_ids)
        .distinct
        .pluck(:ai_model_id)
        .to_set

      missing_models = []
      missing_prices = []
      missing_benchmarks = []

      entries.each do |entry|
        model = models_by_slug[entry.slug]
        if model.nil?
          missing_models << entry.slug
          next
        end

        missing_prices << entry.slug unless priced_model_ids.include?(model.id)
        missing_benchmarks << entry.slug unless benchmarked_model_ids.include?(model.id)
      end

      details = []
      details << "Missing from ai_models: #{missing_models.join(', ')}" if missing_models.any?
      details << "Missing open #{ModelPrice::PRIMARY_SOURCE} base price: #{missing_prices.join(', ')}" if missing_prices.any?
      details << "Missing benchmarks: #{missing_benchmarks.join(', ')}" if missing_benchmarks.any?

      status, summary = if missing_models.any?
        [ :fail, "#{missing_models.size}/#{entries.size} tracked models missing from Gold" ]
      elsif missing_prices.any? || missing_benchmarks.any?
        [ :warn, "All #{entries.size} models loaded, but some lack open prices or benchmarks" ]
      else
        [ :pass, "All #{entries.size}/#{entries.size} tracked models have open prices and benchmarks" ]
      end

      CheckResult.new(
        name: "crosswalk_coverage",
        source: "gold",
        status: status,
        summary: summary,
        details: details
      )
    end

    def check_price_discrepancy
      slugs = @crosswalk.all.map(&:slug)
      models_by_id = AiModel.where(slug: slugs).index_by(&:id)

      prices_by_model = ModelPrice.current
        .where(ai_model_id: models_by_id.keys, source: SOURCES, min_prompt_tokens: 0)
        .group_by(&:ai_model_id)

      compared_count = 0
      discrepancies = []

      models_by_id.each_value do |model|
        by_source = prices_by_model.fetch(model.id, []).index_by(&:source)
        or_price = by_source["openrouter"]
        aa_price = by_source["artificial_analysis"]
        next if or_price.nil? || aa_price.nil?

        compared_count += 1

        %i[input_price_per_million output_price_per_million].each do |field|
          direction = field == :input_price_per_million ? "input" : "output"
          note = compare_prices(model.slug, direction, or_price.public_send(field), aa_price.public_send(field))
          discrepancies << note if note
        end
      end

      threshold_pct = (PRICE_DISCREPANCY_THRESHOLD * 100).to_i

      if compared_count.zero?
        CheckResult.new(
          name: "price_discrepancy",
          source: "cross_source",
          status: :warn,
          summary: "No tracked models have open base prices from both sources to compare",
          details: []
        )
      elsif discrepancies.any?
        CheckResult.new(
          name: "price_discrepancy",
          source: "cross_source",
          status: :warn,
          summary: "#{discrepancies.size} price discrepancy(ies) > #{threshold_pct}% across #{compared_count} compared models",
          details: discrepancies
        )
      else
        CheckResult.new(
          name: "price_discrepancy",
          source: "cross_source",
          status: :pass,
          summary: "All #{compared_count} compared models within #{threshold_pct}% across OpenRouter and Artificial Analysis",
          details: []
        )
      end
    end

    def compare_prices(slug, direction, or_val, aa_val)
      return nil if or_val == aa_val

      if or_val.zero? || aa_val.zero?
        return "#{slug} #{direction}: openrouter=$#{format_price(or_val)} vs artificial_analysis=$#{format_price(aa_val)} (free vs paid)"
      end

      ratio = (or_val - aa_val).abs / [ or_val, aa_val ].min
      return nil if ratio <= PRICE_DISCREPANCY_THRESHOLD

      pct = (ratio * 100).round(1).to_s("F")
      "#{slug} #{direction}: openrouter=$#{format_price(or_val)} vs artificial_analysis=$#{format_price(aa_val)} (#{pct}% diff)"
    end

    def format_price(decimal)
      format("%.4f", decimal).sub(/0+\z/, "").sub(/\.\z/, ".00").then do |s|
        s.include?(".") && s.split(".").last.length == 1 ? "#{s}0" : s
      end
    end

    def measure_key_path(rows, path)
      parent_path = path[0...-1]
      leaf_key = path.last

      eligible_nodes = rows.filter_map { |row| dig_parent_hash(row, parent_path) }
      present_count = eligible_nodes.count { |node| node.key?(leaf_key) }
      [ present_count, eligible_nodes.size ]
    end

    def dig_parent_hash(node, parent_path)
      parent_path.each do |segment|
        return nil unless node.is_a?(Hash) && node.key?(segment)

        node = node[segment]
      end
      node.is_a?(Hash) ? node : nil
    end
  end
end
