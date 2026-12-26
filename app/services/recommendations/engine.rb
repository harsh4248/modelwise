require "bigdecimal"

module Recommendations
  class Engine
    CAPABILITIES = %w[vision audio file tool_calling structured_output reasoning].freeze
    WEIGHT_KEYS = %i[quality cost speed].freeze

    DEFAULT_PROFILE = {
      benchmark: "artificial_analysis_intelligence_index",
      weights: { quality: 0.45, cost: 0.35, speed: 0.20 }.freeze
    }.freeze

    TASK_PROFILES = {
      "coding" => {
        benchmark: "artificial_analysis_engineering_index",
        weights: { quality: 0.55, cost: 0.25, speed: 0.20 }.freeze
      },
      "summarization" => {
        benchmark: "artificial_analysis_intelligence_index",
        weights: { quality: 0.40, cost: 0.40, speed: 0.20 }.freeze
      },
      "support_chat" => {
        benchmark: "artificial_analysis_intelligence_index",
        weights: { quality: 0.25, cost: 0.35, speed: 0.40 }.freeze
      },
      "data_extraction" => {
        benchmark: "artificial_analysis_intelligence_index",
        weights: { quality: 0.45, cost: 0.35, speed: 0.20 }.freeze
      },
      "long_document_analysis" => {
        benchmark: "artificial_analysis_intelligence_index",
        weights: { quality: 0.45, cost: 0.40, speed: 0.15 }.freeze
      }
    }.freeze

    BENCHMARK_LABELS = {
      "artificial_analysis_engineering_index" => "Engineering Index",
      "artificial_analysis_intelligence_index" => "Intelligence Index"
    }.freeze

    RankedModel = Data.define(
      :rank,
      :ai_model,
      :total_score,
      :sub_scores,
      :base_weights,
      :effective_weights,
      :missing_metrics,
      :benchmark_name,
      :benchmark_score,
      :pricing_tier,
      :cost_per_1k,
      :savings_vs_max_per_1k,
      :savings_pct_vs_max,
      :reasons
    )

    ExcludedModel = Data.define(:ai_model, :reasons)

    Result = Data.define(
      :task_type,
      :benchmark_name,
      :preset_weights,
      :base_weights,
      :custom_weights_applied,
      :input_tokens,
      :output_tokens,
      :required_capabilities,
      :max_cost_per_1k,
      :min_context_window,
      :ranked,
      :excluded,
      :data_as_of
    )

    Candidate = Struct.new(:ai_model, :pricing_tier, :cost_per_1k, :benchmark_score, keyword_init: true)

    def self.profile_for(task_slug)
      TASK_PROFILES.fetch(task_slug.to_s, DEFAULT_PROFILE)
    end

    def self.call(
      task_type:,
      weights: nil,
      required_capabilities: [],
      max_cost_per_1k: nil,
      min_context_window: nil
    )
      new(
        task_type: task_type,
        weights: weights,
        required_capabilities: required_capabilities,
        max_cost_per_1k: max_cost_per_1k,
        min_context_window: min_context_window
      ).call
    end

    def initialize(task_type:, weights: nil, required_capabilities: [], max_cost_per_1k: nil, min_context_window: nil)
      @task_type = task_type.is_a?(TaskType) ? task_type : TaskType.find_by!(slug: task_type.to_s)
      @profile = self.class.profile_for(@task_type.slug)
      @preset_weights = @profile[:weights]
      @base_weights, @custom_weights_applied = resolve_weights(weights)
      @required_capabilities = Array(required_capabilities).map(&:to_s).select { |c| CAPABILITIES.include?(c) }.uniq
      @max_cost_per_1k = parse_positive_decimal(max_cost_per_1k)
      @input_tokens = @task_type.typical_input_tokens
      @output_tokens = @task_type.typical_output_tokens
      default_min_context = @input_tokens + @output_tokens
      requested_min_context = parse_positive_integer(min_context_window)
      @min_context_window = [ default_min_context, requested_min_context ].compact.max
    end

    def call
      models = AiModel.includes(:provider, :benchmarks, :model_prices).order(:slug).to_a
      data_as_of = models.filter_map(&:last_synced_at).max

      candidates, excluded = partition_models(models)
      ranked = score_and_rank(candidates)

      Result.new(
        task_type: @task_type,
        benchmark_name: @profile[:benchmark],
        preset_weights: @preset_weights,
        base_weights: @base_weights,
        custom_weights_applied: @custom_weights_applied,
        input_tokens: @input_tokens,
        output_tokens: @output_tokens,
        required_capabilities: @required_capabilities,
        max_cost_per_1k: @max_cost_per_1k,
        min_context_window: @min_context_window,
        ranked: ranked,
        excluded: excluded,
        data_as_of: data_as_of
      )
    end

    private

    def resolve_weights(raw_weights)
      return [ @preset_weights, false ] if raw_weights.blank?

      hash = raw_weights.to_h.transform_keys { |k| k.to_s.to_sym }
      parsed = WEIGHT_KEYS.index_with do |key|
        val = hash[key]
        next 0.0 if val.nil? || val.to_s.strip.empty?

        numeric = Float(val)
        numeric.positive? ? numeric : 0.0
      rescue ArgumentError, TypeError
        0.0
      end

      total = parsed.values.sum
      return [ @preset_weights, false ] if total <= 0.0

      normalized = parsed.transform_values { |v| (v / total).round(4) }
      # Keep exact sum = 1.0 by absorbing rounding residue into the largest weight
      drift = (1.0 - normalized.values.sum).round(4)
      if drift != 0.0
        largest_key = normalized.max_by { |_, v| v }.first
        normalized[largest_key] = (normalized[largest_key] + drift).round(4)
      end

      is_custom = WEIGHT_KEYS.any? { |k| (normalized[k] - @preset_weights[k]).abs > 0.0005 }
      [ normalized.freeze, is_custom ]
    end

    def partition_models(models)
      candidates = []
      excluded = []

      models.each do |model|
        reasons = []

        price_tier = active_price_tier(model)
        cost_per_1k = price_tier ? compute_cost_per_1k(price_tier) : nil

        if price_tier.nil?
          reasons << "No active #{ModelPrice::PRIMARY_SOURCE} price available"
        elsif @max_cost_per_1k && cost_per_1k > @max_cost_per_1k
          reasons << "Estimated cost $#{format_money(cost_per_1k)}/1K exceeds budget ($#{format_money(@max_cost_per_1k)}/1K)"
        end

        if model.context_window.nil?
          reasons << "Context window is unmeasured (requires >= #{format_tokens(@min_context_window)} tokens)"
        elsif model.context_window < @min_context_window
          reasons << "Context window #{format_tokens(model.context_window)} is below required #{format_tokens(@min_context_window)}"
        end

        missing_caps = @required_capabilities.reject { |cap| model.capabilities[cap] == true }
        if missing_caps.any?
          reasons << "Missing required capability: #{missing_caps.join(', ')}"
        end

        if reasons.any?
          excluded << ExcludedModel.new(ai_model: model, reasons: reasons)
        else
          candidates << Candidate.new(
            ai_model: model,
            pricing_tier: price_tier,
            cost_per_1k: cost_per_1k,
            benchmark_score: latest_benchmark_score(model, @profile[:benchmark])
          )
        end
      end

      [ candidates, excluded ]
    end

    def score_and_rank(candidates)
      return [] if candidates.empty?

      quality_scores = normalize_higher_better(
        candidates.each_with_object({}) { |c, h| h[c.ai_model.id] = c.benchmark_score.to_f if c.benchmark_score }
      )
      cost_scores = normalize_log_lower_better(
        candidates.each_with_object({}) { |c, h| h[c.ai_model.id] = c.cost_per_1k.to_f }
      )
      tps_scores = normalize_higher_better(
        candidates.each_with_object({}) { |c, h| h[c.ai_model.id] = c.ai_model.tokens_per_second.to_f if c.ai_model.tokens_per_second }
      )
      ttft_scores = normalize_log_lower_better(
        candidates.each_with_object({}) { |c, h| h[c.ai_model.id] = c.ai_model.time_to_first_token_ms.to_f if c.ai_model.time_to_first_token_ms }
      )

      most_expensive = candidates.max_by(&:cost_per_1k)

      scored = candidates.map do |candidate|
        model = candidate.ai_model
        speed_parts = [ tps_scores[model.id], ttft_scores[model.id] ].compact
        speed_score = speed_parts.any? ? (speed_parts.sum / speed_parts.size).round(1) : nil

        sub_scores = {
          quality: quality_scores[model.id]&.round(1),
          cost: cost_scores[model.id]&.round(1),
          speed: speed_score
        }.freeze

        effective_weights, missing_metrics = compute_effective_weights(sub_scores)
        total_score = WEIGHT_KEYS.sum do |key|
          score = sub_scores[key]
          score ? score * effective_weights[key] : 0.0
        end.round(1)

        savings = (most_expensive.cost_per_1k - candidate.cost_per_1k).round(4)
        savings_pct = most_expensive.cost_per_1k.positive? ? ((savings / most_expensive.cost_per_1k) * 100).round(1).to_f : 0.0

        reasons = build_reasons(
          candidate: candidate,
          most_expensive: most_expensive,
          savings: savings,
          savings_pct: savings_pct,
          effective_weights: effective_weights,
          missing_metrics: missing_metrics
        )

        RankedModel.new(
          rank: nil,
          ai_model: model,
          total_score: total_score,
          sub_scores: sub_scores,
          base_weights: @base_weights,
          effective_weights: effective_weights,
          missing_metrics: missing_metrics,
          benchmark_name: @profile[:benchmark],
          benchmark_score: candidate.benchmark_score,
          pricing_tier: candidate.pricing_tier,
          cost_per_1k: candidate.cost_per_1k,
          savings_vs_max_per_1k: savings,
          savings_pct_vs_max: savings_pct,
          reasons: reasons
        )
      end

      sorted = scored.sort_by { |r| [ -r.total_score, r.cost_per_1k, r.ai_model.slug ] }
      sorted.each_with_index.map { |item, idx| item.with(rank: idx + 1) }
    end

    def compute_effective_weights(sub_scores)
      missing = WEIGHT_KEYS.select { |k| sub_scores[k].nil? }
      active_keys = WEIGHT_KEYS.select { |k| !sub_scores[k].nil? && @base_weights[k].positive? }
      active_sum = active_keys.sum { |k| @base_weights[k] }

      effective = WEIGHT_KEYS.index_with do |k|
        if active_sum <= 0.0 || !active_keys.include?(k)
          0.0
        else
          (@base_weights[k] / active_sum).round(4)
        end
      end

      [ effective.freeze, missing.freeze ]
    end

    def active_price_tier(model)
      open_prices = model.model_prices.select do |price|
        price.effective_to.nil? && price.source == ModelPrice::PRIMARY_SOURCE
      end

      open_prices
        .select { |price| price.min_prompt_tokens <= @input_tokens }
        .max_by(&:min_prompt_tokens)
    end

    def compute_cost_per_1k(price)
      input_cost = BigDecimal(@input_tokens) * price.input_price_per_million
      output_cost = BigDecimal(@output_tokens) * price.output_price_per_million
      ((input_cost + output_cost) / BigDecimal("1000")).round(4)
    end

    def latest_benchmark_score(model, benchmark_name)
      model.benchmarks
        .select { |b| b.name == benchmark_name }
        .max_by { |b| [ b.measured_at, b.id ] }
        &.score
    end

    def normalize_higher_better(values_by_id)
      return {} if values_by_id.empty?

      min_val, max_val = values_by_id.values.minmax
      values_by_id.transform_values do |val|
        max_val == min_val ? 100.0 : ((val - min_val) / (max_val - min_val)) * 100.0
      end
    end

    def normalize_log_lower_better(values_by_id)
      return {} if values_by_id.empty?

      logged = values_by_id.transform_values { |val| Math.log(val + 1.0) }
      min_val, max_val = logged.values.minmax
      logged.transform_values do |val|
        max_val == min_val ? 100.0 : ((max_val - val) / (max_val - min_val)) * 100.0
      end
    end

    def build_reasons(candidate:, most_expensive:, savings:, savings_pct:, effective_weights:, missing_metrics:)
      model = candidate.ai_model
      tier = candidate.pricing_tier
      reasons = []

      bench_label = BENCHMARK_LABELS.fetch(@profile[:benchmark], @profile[:benchmark].humanize)
      if candidate.benchmark_score
        reasons << "#{bench_label}: #{candidate.benchmark_score.to_s('F')} (Artificial Analysis)"
      else
        reasons << "#{bench_label}: unmeasured (Quality weight set to 0%)"
      end

      tier_label = if tier.min_prompt_tokens.positive?
        "#{format_tokens(tier.min_prompt_tokens)}+ tier"
      else
        "base tier"
      end
      cost_line = "Est. $#{format_money(candidate.cost_per_1k)} / 1K requests " \
        "(#{tier_label}: $#{format_rate(tier.input_price_per_million)} in / $#{format_rate(tier.output_price_per_million)} out per 1M)"
      if savings.positive? && most_expensive.ai_model.id != model.id
        cost_line += " — saves $#{format_money(savings)} (#{savings_pct}%) vs #{most_expensive.ai_model.name}"
      end
      reasons << cost_line

      speed_parts = []
      speed_parts << "#{model.tokens_per_second.round(1).to_s('F')} tok/s" if model.tokens_per_second
      speed_parts << "#{(model.time_to_first_token_ms / 1000.0).round(2)}s first token" if model.time_to_first_token_ms
      if speed_parts.any?
        reasons << "Speed: #{speed_parts.join(' · ')}"
      else
        reasons << "Speed & latency: unmeasured (Speed weight set to 0%)"
      end

      zero_weights = WEIGHT_KEYS.select { |k| effective_weights[k].zero? }
      if missing_metrics.any? || zero_weights.any?
        weight_summary = WEIGHT_KEYS.map { |k| "#{k.to_s.capitalize} #{(effective_weights[k] * 100).round(1)}%" }.join(" / ")
        reasons << "Effective weights applied: #{weight_summary}"
      end

      reasons
    end

    def parse_positive_decimal(value)
      return nil if value.blank?

      decimal = BigDecimal(value.to_s.strip)
      decimal.positive? ? decimal : nil
    rescue ArgumentError, TypeError
      nil
    end

    def parse_positive_integer(value)
      return nil if value.blank?

      int = Integer(value.to_s.strip, 10)
      int.positive? ? int : nil
    rescue ArgumentError, TypeError
      nil
    end

    def format_money(decimal)
      format("%.2f", decimal)
    end

    def format_rate(decimal)
      s = format("%.4f", decimal).sub(/0+\z/, "").sub(/\.\z/, ".00")
      s.include?(".") && s.split(".").last.length == 1 ? "#{s}0" : s
    end

    def format_tokens(count)
      if count >= 1_000_000
        "#{(count / 1_000_000.0).round(2).to_s.sub(/\.0+\z/, '')}M"
      elsif count >= 1_000
        "#{(count / 1_000.0).round(1).to_s.sub(/\.0\z/, '')}K"
      else
        count.to_s
      end
    end
  end
end
