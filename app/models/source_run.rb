class SourceRun < ApplicationRecord
  DEFAULT_LEASE_DURATION = 15.minutes
  MAX_ERROR_MESSAGE_LENGTH = 4_000

  enum :status, {
    running: "running",
    succeeded: "succeeded",
    failed: "failed"
  }, validate: true

  has_many :raw_payloads, dependent: :restrict_with_exception
  has_many :model_prices, dependent: :restrict_with_exception
  has_many :benchmarks, dependent: :restrict_with_exception

  validates :source, presence: true
  validates :started_at, presence: true
  validates :rows_loaded, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validate :finished_at_matches_status
  validate :finished_at_not_before_started_at

  scope :for_source, ->(source) { where(source: source) }
  scope :recent, -> { order(started_at: :desc) }

  # Atomically marks any expired running row for `source` as failed (self-healing
  # lease takeover) and creates a new running SourceRun using the database clock.
  def self.start!(source:, lease_duration: DEFAULT_LEASE_DURATION)
    transaction do
      db_now = db_current_time

      reap_stale!(source: source, now: db_now)

      create!(
        source: source,
        status: "running",
        started_at: db_now,
        lease_expires_at: db_now + lease_duration
      )
    end
  end

  # Marks expired `running` runs (`lease_expires_at < db_now`) as `failed`
  # (`AbandonedRun`) without touching active leases or finished history.
  # Returns the number of reaped runs.
  def self.reap_stale!(source: nil, now: nil)
    db_now = now || db_current_time

    scope = where(status: "running")
      .where("lease_expires_at IS NOT NULL AND lease_expires_at < ?", db_now)
    scope = scope.where(source: source) if source.present?

    scope.update_all(
      status: "failed",
      finished_at: db_now,
      lease_expires_at: nil,
      error_class: "AbandonedRun",
      error_message: "Lease expired before run completed",
      updated_at: db_now
    )
  end

  def self.db_current_time
    raw_time = connection.select_value("SELECT clock_timestamp()")
    raw_time.is_a?(Time) ? raw_time : Time.zone.parse(raw_time.to_s)
  end

  def renew_lease!(lease_duration: DEFAULT_LEASE_DURATION)
    db_now = self.class.db_current_time
    update!(lease_expires_at: db_now + lease_duration)
  end

  def mark_succeeded!(rows_loaded:)
    finished = [ self.class.db_current_time, started_at ].compact.max
    update!(
      status: "succeeded",
      rows_loaded: rows_loaded,
      finished_at: finished,
      lease_expires_at: nil
    )
  end

  def mark_failed!(error_class:, error_message:)
    finished = [ self.class.db_current_time, started_at ].compact.max
    update!(
      status: "failed",
      error_class: error_class.to_s,
      error_message: error_message.to_s.truncate(MAX_ERROR_MESSAGE_LENGTH),
      finished_at: finished,
      lease_expires_at: nil
    )
  end

  private

  def finished_at_matches_status
    if running? && finished_at.present?
      errors.add(:finished_at, "must be blank while run is running")
    elsif !running? && finished_at.blank?
      errors.add(:finished_at, "must be present when run is finished")
    end
  end

  def finished_at_not_before_started_at
    return if started_at.blank? || finished_at.blank?

    if finished_at < started_at
      errors.add(:finished_at, "cannot be earlier than started_at")
    end
  end
end
