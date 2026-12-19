class StgOpenrouterModel < ApplicationRecord
  belongs_to :raw_payload
  belongs_to :source_run

  validates :openrouter_id, presence: true, uniqueness: { scope: :raw_payload_id }
  validates :name, presence: true
  validates :fetched_at, presence: true

  scope :for_payload, ->(raw_payload) { where(raw_payload_id: raw_payload.id) }
end
