class RecommendationsController < ApplicationController
  helper_method :format_money, :format_pct, :format_tokens, :format_utc, :capability_label, :benchmark_label

  def index
    @task_types = TaskType.order(:name).to_a
    @selected_task = select_task(@task_types)
    return if @selected_task.nil?

    @result = Recommendations::Engine.call(
      task_type: @selected_task,
      weights: extracted_weights,
      required_capabilities: Array(params[:capabilities]),
      max_cost_per_1k: params[:max_cost],
      min_context_window: params[:min_context]
    )

    @weight_inputs = {
      quality: (@result.base_weights[:quality] * 100).round,
      cost: (@result.base_weights[:cost] * 100).round,
      speed: (@result.base_weights[:speed] * 100).round
    }
    @charts = Recommendations::ChartData.build(@result)
  end

  private

  def select_task(task_types)
    return nil if task_types.empty?

    if params[:task].present?
      matched = task_types.find { |t| t.slug == params[:task].to_s }
      return matched if matched
    end

    task_types.find { |t| t.slug == "coding" } || task_types.first
  end

  def extracted_weights
    keys = %i[quality_weight cost_weight speed_weight]
    return nil unless keys.any? { |k| params[k].present? }

    {
      quality: params[:quality_weight],
      cost: params[:cost_weight],
      speed: params[:speed_weight]
    }
  end

  def format_money(decimal)
    format("$%.2f", decimal)
  end

  def format_pct(weight)
    pct = (weight * 100).round(1)
    pct == pct.to_i ? "#{pct.to_i}%" : "#{pct}%"
  end

  def format_tokens(count)
    return "—" if count.nil?

    if count >= 1_000_000
      "#{(count / 1_000_000.0).round(2).to_s.sub(/\.0+\z/, '')}M"
    elsif count >= 1_000
      "#{(count / 1_000.0).round(1).to_s.sub(/\.0\z/, '')}K"
    else
      count.to_s
    end
  end

  def format_utc(timestamp)
    return "—" if timestamp.nil?

    timestamp.utc.strftime("%Y-%m-%d %H:%M UTC")
  end

  def capability_label(cap)
    cap.to_s.tr("_", " ").split.map(&:capitalize).join(" ")
  end

  def benchmark_label(name)
    Recommendations::Engine::BENCHMARK_LABELS.fetch(name, name.to_s.humanize)
  end
end
