require "digest"

# A revocable API session. Only the SHA-256 digest of the bearer token is
# stored; the plain token exists only in the response that issues it.
# Revoking a session means deleting its row.
class AuthToken < ApplicationRecord
  TOKEN_BYTES = 32
  LAST_USED_THROTTLE = 5.minutes
  MAX_SESSION_TTL_DAYS = 3650

  belongs_to :user

  validates :token_digest, presence: true, uniqueness: true
  validates :expires_at, presence: true

  # A session is valid only while expires_at is strictly in the future.
  scope :active, -> { where(arel_table[:expires_at].gt(Time.current)) }

  class << self
    # Creates a new independent session and returns [auth_token, plain_token].
    def issue_for(user, ttl: session_ttl)
      plain_token = SecureRandom.urlsafe_base64(TOKEN_BYTES)
      now = Time.current
      auth_token = without_sql_logging do
        create!(
          user: user,
          token_digest: digest(plain_token),
          expires_at: now + ttl,
          last_used_at: now
        )
      end
      [ auth_token, plain_token ]
    end

    def digest(plain_token)
      Digest::SHA256.hexdigest(plain_token.to_s)
    end

    def find_active_by_token(plain_token)
      return if plain_token.blank?

      without_sql_logging do
        active.includes(:user).find_by(token_digest: digest(plain_token))
      end
    end

    # Query log tags make Rails inline SQL values instead of using bind
    # parameters, so debug-level SQL logs would print token digests (bind
    # filtering via filter_parameters does not apply). Queries that carry a
    # digest run with SQL logging silenced.
    def without_sql_logging(&block)
      logger = ActiveRecord::Base.logger
      logger ? logger.silence(&block) : yield
    end

    def session_ttl
      parse_session_ttl_days(Rails.configuration.x.auth.session_ttl_days).days
    end

    # Validates the configured session length (AUTH_SESSION_TTL_DAYS).
    def parse_session_ttl_days(value)
      text = value.to_s
      days = text.match?(/\A\d+\z/) ? text.to_i : nil

      unless days&.positive? && days <= MAX_SESSION_TTL_DAYS
        raise ArgumentError,
          "AUTH_SESSION_TTL_DAYS must be a whole number of days between 1 and " \
          "#{MAX_SESSION_TTL_DAYS} (got #{value.inspect})"
      end

      days
    end
  end

  # Records usage at most once per LAST_USED_THROTTLE. The conditional UPDATE
  # targets the existing row, so a session revoked in the meantime is neither
  # recreated nor revived. Returns true when the row was updated.
  def touch_last_used!
    now = Time.current
    threshold = now - LAST_USED_THROTTLE
    return false if last_used_at && last_used_at > threshold

    updated = self.class.active
      .where(id: id)
      .where("last_used_at IS NULL OR last_used_at <= ?", threshold)
      .update_all(last_used_at: now)
    return false if updated.zero?

    self.last_used_at = now
    clear_attribute_changes([ :last_used_at ])
    true
  end
end
