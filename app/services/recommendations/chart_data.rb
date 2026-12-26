module Recommendations
  class ChartData
    PLOT_WIDTH = 560
    PLOT_HEIGHT = 320
    PAD_LEFT = 54
    PAD_RIGHT = 32
    PAD_TOP = 28
    PAD_BOTTOM = 50

    ScatterPoint = Data.define(
      :rank,
      :slug,
      :name,
      :provider_name,
      :cost_per_1k,
      :benchmark_score,
      :total_score,
      :x,
      :y,
      :label_x,
      :label_y,
      :label_anchor,
      :pareto_optimal
    )

    AxisTick = Data.define(:position, :label)

    ScatterChart = Data.define(
      :width,
      :height,
      :plot_left,
      :plot_right,
      :plot_top,
      :plot_bottom,
      :points,
      :frontier_polyline,
      :x_ticks,
      :y_ticks
    )

    SpeedBar = Data.define(
      :rank,
      :slug,
      :name,
      :provider_name,
      :tokens_per_second,
      :ttft_seconds,
      :width_pct
    )

    Bundle = Data.define(:scatter, :speed_bars)

    def self.build(result)
      new(result).build
    end

    def initialize(result)
      @result = result
    end

    def build
      Bundle.new(
        scatter: build_scatter,
        speed_bars: build_speed_bars
      )
    end

    private

    def build_scatter
      items = @result.ranked.select { |item| item.benchmark_score.present? }
      return nil if items.size < 2

      plot_left = PAD_LEFT
      plot_right = PLOT_WIDTH - PAD_RIGHT
      plot_top = PAD_TOP
      plot_bottom = PLOT_HEIGHT - PAD_BOTTOM
      inner_w = (plot_right - plot_left).to_f
      inner_h = (plot_bottom - plot_top).to_f

      log_costs = items.map { |i| Math.log(i.cost_per_1k.to_f + 1.0) }
      min_log, max_log = log_costs.minmax
      log_span = max_log - min_log
      if log_span.zero?
        min_log -= 0.5
        max_log += 0.5
        log_span = 1.0
      else
        margin = log_span * 0.08
        min_log = [ min_log - margin, 0.0 ].max
        max_log += margin
        log_span = max_log - min_log
      end

      scores = items.map { |i| i.benchmark_score.to_f }
      min_y, max_y = scores.minmax
      y_span = max_y - min_y
      if y_span.zero?
        min_y = [ min_y - 5.0, 0.0 ].max
        max_y += 5.0
      else
        margin = [ y_span * 0.12, 2.0 ].max
        min_y = [ (min_y - margin).floor.to_f, 0.0 ].max
        max_y = (max_y + margin).ceil.to_f
      end
      y_span = max_y - min_y

      pareto_slugs = compute_pareto_slugs(items)

      raw_points = items.map do |item|
        log_c = Math.log(item.cost_per_1k.to_f + 1.0)
        x = (plot_left + ((log_c - min_log) / log_span) * inner_w).round(1)
        y = (plot_bottom - ((item.benchmark_score.to_f - min_y) / y_span) * inner_h).round(1)
        anchor = x > (plot_right - 120) ? "end" : "start"
        label_x = anchor == "end" ? (x - 9).round(1) : (x + 9).round(1)

        ScatterPoint.new(
          rank: item.rank,
          slug: item.ai_model.slug,
          name: item.ai_model.name,
          provider_name: item.ai_model.provider.name,
          cost_per_1k: item.cost_per_1k,
          benchmark_score: item.benchmark_score,
          total_score: item.total_score,
          x: x,
          y: y,
          label_x: label_x,
          label_y: (y + 4).round(1),
          label_anchor: anchor,
          pareto_optimal: pareto_slugs.include?(item.ai_model.slug)
        )
      end

      points = resolve_label_overlaps(raw_points, plot_top: plot_top, plot_bottom: plot_bottom)

      frontier_points = points
        .select(&:pareto_optimal)
        .sort_by { |pt| [ pt.cost_per_1k, -pt.benchmark_score ] }
      frontier_polyline = frontier_points.map { |pt| "#{pt.x},#{pt.y}" }.join(" ")

      x_ticks = build_x_ticks(min_log: min_log, max_log: max_log, plot_left: plot_left, inner_w: inner_w)
      y_ticks = build_y_ticks(min_y: min_y, max_y: max_y, plot_bottom: plot_bottom, inner_h: inner_h)

      ScatterChart.new(
        width: PLOT_WIDTH,
        height: PLOT_HEIGHT,
        plot_left: plot_left,
        plot_right: plot_right,
        plot_top: plot_top,
        plot_bottom: plot_bottom,
        points: points,
        frontier_polyline: frontier_polyline,
        x_ticks: x_ticks,
        y_ticks: y_ticks
      )
    end

    def compute_pareto_slugs(items)
      sorted = items.sort_by { |item| [ item.cost_per_1k, -item.benchmark_score.to_f ] }
      best_quality = -Float::INFINITY
      pareto = Set.new

      sorted.each do |item|
        q = item.benchmark_score.to_f
        if q > best_quality
          pareto << item.ai_model.slug
          best_quality = q
        end
      end

      pareto
    end

    def resolve_label_overlaps(points, plot_top:, plot_bottom:)
      placed = []

      points.sort_by { |pt| [ pt.y, pt.x ] }.map do |pt|
        adjusted_y = pt.label_y

        placed.each do |other|
          if (pt.x - other.x).abs < 95 && (adjusted_y - other.label_y).abs < 14
            adjusted_y = other.label_y + 14
          end
        end

        adjusted_y = adjusted_y.clamp(plot_top + 10, plot_bottom - 4).round(1)
        updated = pt.with(label_y: adjusted_y)
        placed << updated
        updated
      end
    end

    def build_x_ticks(min_log:, max_log:, plot_left:, inner_w:)
      4.times.map do |i|
        fraction = i / 3.0
        log_val = min_log + fraction * (max_log - min_log)
        cost = [ Math.exp(log_val) - 1.0, 0.0 ].max
        pos = (plot_left + fraction * inner_w).round(1)
        AxisTick.new(position: pos, label: format_compact_cost(cost))
      end
    end

    def build_y_ticks(min_y:, max_y:, plot_bottom:, inner_h:)
      4.times.map do |i|
        fraction = i / 3.0
        val = min_y + fraction * (max_y - min_y)
        pos = (plot_bottom - fraction * inner_h).round(1)
        AxisTick.new(position: pos, label: val.round(0).to_i.to_s)
      end
    end

    def build_speed_bars
      items = @result.ranked.select { |item| item.ai_model.tokens_per_second.present? }
      return [] if items.empty?

      sorted = items.sort_by { |item| [ -item.ai_model.tokens_per_second.to_f, item.ai_model.slug ] }
      max_tps = sorted.first.ai_model.tokens_per_second.to_f

      sorted.map do |item|
        model = item.ai_model
        tps = model.tokens_per_second.to_f
        width_pct = max_tps.positive? ? ((tps / max_tps) * 100.0).round(1) : 0.0
        ttft_s = model.time_to_first_token_ms ? (model.time_to_first_token_ms / 1000.0).round(2) : nil

        SpeedBar.new(
          rank: item.rank,
          slug: model.slug,
          name: model.name,
          provider_name: model.provider.name,
          tokens_per_second: model.tokens_per_second.round(1),
          ttft_seconds: ttft_s,
          width_pct: width_pct
        )
      end
    end

    def format_compact_cost(cost)
      if cost >= 100
        "$#{cost.round(0).to_i}"
      elsif cost >= 10
        "$#{cost.round(1)}"
      else
        format("$%.2f", cost)
      end
    end
  end
end
