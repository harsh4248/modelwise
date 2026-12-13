class Benchmark < ApplicationRecord
  UNITS = %w[percent ratio elo score].freeze

  belongs_to :ai_model
  belongs_to :source_run, optional: true
  belongs_to :raw_payload, optional: true

  normalizes :name, with: ->(value) { value.strip.downcase }

  validates :name, presence: true
  validates :source, presence: true
  validates :measured_at, presence: true
  validates :unit, presence: true, inclusion: { in: UNITS }
  validates :score, numericality: { greater_than_or_equal_to: 0 }
  validates :name, uniqueness: { scope: [ :ai_model_id, :source, :measured_at ] }
  validate :score_within_unit_bounds
  validate :lineage_consistent

  scope :for_benchmark, ->(name) { where(name: name.to_s.strip.downcase) }
  scope :latest_first, -> { order(measured_at: :desc) }

  private

  def score_within_unit_bounds
    return if score.blank? || unit.blank?

    if unit == "percent" && score > 100
      errors.add(:score, "must be less than or equal to 100 for percent unit")
    elsif unit == "ratio" && score > 1
      errors.add(:score, "must be less than or equal to 1 for ratio unit")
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
end
