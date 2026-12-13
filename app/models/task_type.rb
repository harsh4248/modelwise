class TaskType < ApplicationRecord
  SLUG_FORMAT = /\A[a-z0-9]+(?:[-_][a-z0-9]+)*\z/

  normalizes :slug, with: ->(value) { value.strip.downcase }

  validates :slug, presence: true, uniqueness: true, format: { with: SLUG_FORMAT }
  validates :name, presence: true, uniqueness: true
  validates :typical_input_tokens, numericality: { only_integer: true, greater_than: 0 }
  validates :typical_output_tokens, numericality: { only_integer: true, greater_than: 0 }
end
