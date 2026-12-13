class Provider < ApplicationRecord
  SLUG_FORMAT = /\A[a-z0-9]+(?:[-_][a-z0-9]+)*\z/

  has_many :ai_models, dependent: :restrict_with_exception

  normalizes :slug, with: ->(value) { value.strip.downcase }

  validates :slug, presence: true, uniqueness: true, format: { with: SLUG_FORMAT }
  validates :name, presence: true, uniqueness: true
end
