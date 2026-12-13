require "digest"
require "json"

class RawPayload < ApplicationRecord
  belongs_to :source_run
  has_many :model_prices, dependent: :restrict_with_exception
  has_many :benchmarks, dependent: :restrict_with_exception

  before_validation :sync_source_from_run
  before_validation :assign_payload_hash

  validates :source, presence: true
  validates :raw_body, exclusion: { in: [ nil ] }
  validates :payload_hash, presence: true
  validates :fetched_at, presence: true
  validate :source_matches_source_run

  scope :for_source, ->(source) { where(source: source) }
  scope :latest_first, -> { order(fetched_at: :desc) }

  # Archives exact response bytes and populates `payload` (jsonb) when the body
  # is valid JSON supported by PostgreSQL, or records `parse_error` otherwise.
  def self.capture!(source_run:, raw_body:, fetched_at: Time.current, endpoint: nil, content_type: nil, http_status: nil)
    body_bytes = raw_body.nil? ? nil : raw_body.to_s
    parsed_payload, parse_error = parse_json_for_jsonb(body_bytes)

    create!(
      source_run: source_run,
      source: source_run.source,
      endpoint: endpoint,
      content_type: content_type,
      raw_body: body_bytes,
      payload: parsed_payload,
      parse_error: parse_error,
      http_status: http_status,
      fetched_at: fetched_at
    )
  end

  def self.compute_hash(raw_body)
    Digest::SHA256.hexdigest(raw_body.to_s)
  end

  def self.parse_json_for_jsonb(body_bytes)
    return [ nil, nil ] if body_bytes.nil? || body_bytes.empty?

    utf8_body = body_bytes.dup.force_encoding(Encoding::UTF_8)
    unless utf8_body.valid_encoding?
      return [ nil, "Invalid UTF-8 byte sequence" ]
    end

    if utf8_body.include?("\x00") || utf8_body.include?("\\u0000")
      return [ nil, "Contains NUL byte unsupported by PostgreSQL jsonb" ]
    end

    [ JSON.parse(utf8_body), nil ]
  rescue JSON::ParserError => e
    [ nil, e.message ]
  end

  # Raw payloads are append-only audit records.
  def readonly?
    persisted?
  end

  private

  def sync_source_from_run
    self.source = source_run.source if source.blank? && source_run.present?
  end

  def assign_payload_hash
    return if raw_body.nil?

    self.payload_hash = self.class.compute_hash(raw_body)
  end

  def source_matches_source_run
    return if source.blank? || source_run.blank?

    if source != source_run.source
      errors.add(:source, "must match source_run source")
    end
  end
end
