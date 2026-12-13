require "bigdecimal"

class ModelPrice < ApplicationRecord
  class StalePriceError < StandardError; end

  PRIMARY_SOURCE = "openrouter"
  PRICE_SCALE = 6
  IMMUTABLE_ATTRIBUTES = %w[
    ai_model_id
    source
    min_prompt_tokens
    input_price_per_million
    output_price_per_million
    cached_input_price_per_million
    cache_write_price_per_million
    currency
    effective_from
  ].freeze

  belongs_to :ai_model
  belongs_to :source_run, optional: true
  belongs_to :raw_payload, optional: true

  normalizes :currency, with: ->(value) { value.strip.upcase }

  validates :source, presence: true
  validates :min_prompt_tokens, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :input_price_per_million, numericality: { greater_than_or_equal_to: 0 }
  validates :output_price_per_million, numericality: { greater_than_or_equal_to: 0 }
  validates :cached_input_price_per_million, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :cache_write_price_per_million, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :currency, inclusion: { in: %w[USD] }
  validates :effective_from, presence: true
  validate :effective_to_after_effective_from
  validate :lineage_consistent
  validate :price_fields_immutable, on: :update

  scope :current, -> { where(effective_to: nil) }
  scope :for_source, ->(source) { where(source: source) }
  scope :as_of, ->(time) { where("effective_from <= :t AND (effective_to IS NULL OR effective_to > :t)", t: time) }
  scope :history, -> { order(effective_from: :desc) }

  # Records a price observation using SCD Type 2 semantics:
  # - Locks the parent AiModel row to serialize concurrent price writers.
  # - Compares rounded BigDecimal values; unchanged observations are a no-op.
  # - On change, closes the current row before inserting the new open row.
  def self.record_price!(
    ai_model:,
    source:,
    input_price_per_million:,
    output_price_per_million:,
    cached_input_price_per_million: nil,
    cache_write_price_per_million: nil,
    min_prompt_tokens: 0,
    currency: "USD",
    effective_at: Time.current,
    source_run: nil,
    raw_payload: nil
  )
    normalized_currency = currency.to_s.strip.upcase
    normalized_input = normalize_price(input_price_per_million)
    normalized_output = normalize_price(output_price_per_million)
    normalized_cached = normalize_price(cached_input_price_per_million)
    normalized_cache_write = normalize_price(cache_write_price_per_million)

    ai_model.with_lock("FOR NO KEY UPDATE") do
      current_price = where(
        ai_model_id: ai_model.id,
        source: source,
        min_prompt_tokens: min_prompt_tokens
      ).current.first

      if current_price.present?
        same_prices = current_price.matches_pricing?(
          input: normalized_input,
          output: normalized_output,
          cached_input: normalized_cached,
          cache_write: normalized_cache_write,
          currency: normalized_currency
        )
        return current_price if same_prices

        if effective_at <= current_price.effective_from
          raise StalePriceError,
            "Cannot record changed price at #{effective_at} on or before current effective_from #{current_price.effective_from}"
        end

        current_price.update!(effective_to: effective_at)
      end

      create!(
        ai_model: ai_model,
        source: source,
        min_prompt_tokens: min_prompt_tokens,
        input_price_per_million: normalized_input,
        output_price_per_million: normalized_output,
        cached_input_price_per_million: normalized_cached,
        cache_write_price_per_million: normalized_cache_write,
        currency: normalized_currency,
        effective_from: effective_at,
        effective_to: nil,
        source_run: source_run,
        raw_payload: raw_payload
      )
    end
  end

  def self.normalize_price(value)
    return nil if value.nil?

    BigDecimal(value.to_s).round(PRICE_SCALE)
  end

  def matches_pricing?(input:, output:, cached_input:, cache_write:, currency:)
    input_price_per_million == input &&
      output_price_per_million == output &&
      cached_input_price_per_million == cached_input &&
      cache_write_price_per_million == cache_write &&
      self.currency == currency
  end

  private

  def effective_to_after_effective_from
    return if effective_from.blank? || effective_to.blank?

    if effective_to <= effective_from
      errors.add(:effective_to, "must be after effective_from")
    end
  end

  def lineage_consistent
    if raw_payload_id.present? && source_run_id.blank?
      errors.add(:source_run, "must be present when raw_payload is set")
    end

    if source_run.present? && source != source_run.source
      errors.add(:source, "must match source_run source")
    end

    if raw_payload.present? && source_run_id.present? && raw_payload.source_run_id != source_run_id
      errors.add(:raw_payload, "must belong to the specified source_run")
    end
  end

  def price_fields_immutable
    IMMUTABLE_ATTRIBUTES.each do |attr|
      if will_save_change_to_attribute?(attr)
        errors.add(attr, "cannot be modified after creation (insert a new price version instead)")
      end
    end

    if will_save_change_to_attribute?("effective_to") && attribute_in_database("effective_to").present?
      errors.add(:effective_to, "cannot be modified once a price period is closed")
    end
  end
end
