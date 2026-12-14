# typed: true

# Pins exactly one provider per (instrument, capability) and tracks its
# health. The scheduler consults consecutive_failures/last_attempt_at for
# exponential backoff and skips disabled links.
class InstrumentDataLink < ApplicationRecord
  belongs_to :security

  typed_enum :capability, MarketData::Capability
  typed_enum :provider, MarketData::Provider
  validates :capability, uniqueness: { scope: :security_id }

  scope :enabled, -> { where(disabled: false) }

  BACKOFF_BASE = 30.minutes
  # A provider that says "no such symbol" (or answers with nothing) this many
  # times running isn't going to start pricing the instrument: stop asking.
  # Only permanent answers count — an outage never disables a link. A manual
  # refresh or a repin re-enables it.
  DISABLE_AFTER = 4

  def in_backoff?
    attempted_at = last_attempt_at
    return false if consecutive_failures.zero? || attempted_at.nil?

    delay = BACKOFF_BASE * (2**[ consecutive_failures - 1, 5 ].min)
    attempted_at + delay > Time.current
  end

  def record_success!
    update!(consecutive_failures: 0, last_success_at: Time.current,
            last_attempt_at: Time.current, last_error: nil)
  end

  def record_failure!(error, permanent: false)
    failures = consecutive_failures + 1
    update!(consecutive_failures: failures,
            disabled: disabled || (permanent && failures >= DISABLE_AFTER),
            last_attempt_at: Time.current, last_error: error.to_s.truncate(255))
  end

  # Clears backoff and re-enables the link — a person asked for this
  # instrument again.
  def reset_health!
    update!(consecutive_failures: 0, disabled: false, last_error: nil)
  end
end
