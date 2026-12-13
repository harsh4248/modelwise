class AiModel < ApplicationRecord
  SLUG_FORMAT = /\A[a-z0-9]+(?:[-_.][a-z0-9]+)*\z/
  ALLOWED_CAPABILITIES = %w[vision tool_calling structured_output reasoning audio file].freeze

  enum :status, {
    active: "active",
    preview: "preview",
    deprecated: "deprecated",
    retired: "retired"
  }, validate: true

  belongs_to :provider
  has_many :model_prices, dependent: :restrict_with_exception
  has_one :current_price,
    -> { current.where(source: ModelPrice::PRIMARY_SOURCE, min_prompt_tokens: 0) },
    class_name: "ModelPrice"
  has_many :benchmarks, dependent: :restrict_with_exception

  normalizes :slug, with: ->(value) { value.strip.downcase }

  validates :slug, presence: true, uniqueness: true, format: { with: SLUG_FORMAT }
  validates :name, presence: true
  validates :api_identifier, uniqueness: { scope: :provider_id }, allow_nil: true
  validates :context_window, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :max_output_tokens, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :tokens_per_second, numericality: { greater_than: 0 }, allow_nil: true
  validates :time_to_first_token_ms, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validate :capabilities_valid

  private

  def capabilities_valid
    unless capabilities.is_a?(Hash)
      errors.add(:capabilities, "must be a JSON object")
      return
    end

    unknown_keys = capabilities.keys.map(&:to_s) - ALLOWED_CAPABILITIES
    if unknown_keys.any?
      errors.add(:capabilities, "contains unsupported keys: #{unknown_keys.join(', ')}")
    end

    non_boolean_keys = capabilities.reject { |_, value| value == true || value == false }.keys
    if non_boolean_keys.any?
      errors.add(:capabilities, "values must be booleans for keys: #{non_boolean_keys.join(', ')}")
    end
  end
end
