class UserSanction < ApplicationRecord
  include CommunityMembers

  belongs_to :building
  belongs_to :user
  belongs_to :created_by, class_name: "User", optional: true
  belongs_to :lifted_by, class_name: "User", optional: true

  # Automatic sanctions: three language incidents inside WINDOW. The first lasts
  # FIRST_DURATION, later ones REPEAT_DURATION. Exact seconds, so a change of
  # clock in America/Santiago never shifts them.
  AUTOMATIC_REASON = "repeated_inappropriate_language"
  INCIDENTS_THRESHOLD = 3
  WINDOW = 168.hours
  FIRST_DURATION = 72.hours
  REPEAT_DURATION = 120.hours

  # A sanction stops blocking at the earlier of ends_at and lifted_at.
  EFFECTIVE_END_SQL = "LEAST(user_sanctions.ends_at, COALESCE(user_sanctions.lifted_at, user_sanctions.ends_at))".freeze

  # Raised when the user is under an active sanction. +ends_at+ is the
  # effective end of the blocking.
  class ActiveError < StandardError
    attr_reader :ends_at

    def initialize(ends_at)
      @ends_at = ends_at
      super("User is under an active sanction")
    end
  end

  # Raised when a sanction could not be recorded. Fixed message and no cause on
  # purpose: the database error carries the failing row.
  class PersistenceError < StandardError
    def initialize
      super("Could not record the sanction")
    end
  end

  # Blocking at +time+: starts_at <= time < effective end.
  scope :active_at, ->(time) { where("user_sanctions.starts_at <= :time AND #{EFFECTIVE_END_SQL} > :time", time: time) }

  normalizes :reason, with: ->(reason) { reason.strip }

  validates :starts_at, presence: true
  validates :ends_at, presence: true
  validates :reason, presence: true
  validate :ends_at_after_starts_at
  validates_community_members :user, :created_by, :lifted_by

  class << self
    # The active sanction of +user+ at +time+ (the one that blocks longest), or nil.
    # Never served from the query cache: callers read it right after taking the
    # user's lock to see sanctions committed while they waited.
    def active_for(user, time)
      uncached do
        where(user_id: user.id).active_at(time).order(Arel.sql("#{EFFECTIVE_END_SQL} DESC")).first
      end
    end

    def ensure_not_sanctioned!(user, time)
      sanction = active_for(user, time)
      raise ActiveError, sanction.effective_ends_at if sanction
    end

    # Called right after a language incident was recorded at +now+, inside the
    # transaction that holds the user's lock. Creates the sanction when the
    # user reached INCIDENTS_THRESHOLD eligible incidents and returns it, or nil.
    #
    # Eligible incidents (the counting boundary):
    # - language incidents of the user with created_at > now - WINDOW;
    # - created_at > the latest starts_at: the incident that triggered a
    #   sanction is stamped with its starts_at, so it never counts again;
    # - created_at >= the latest effective end: nothing is recorded while a
    #   sanction blocks, so everything from that instant on is new. An incident
    #   at the exact expiry counts.
    # Lifting a sanction early moves its effective end earlier but never
    # reopens incidents at or before starts_at.
    #
    # Repeat offender (duration only): an earlier automatic sanction that was
    # not lifted. It never expires. It is independent of the boundary above.
    # Any failure raises PersistenceError (no cause) and the caller's
    # transaction rolls the new incident back too.
    def escalate_for_language!(user:, now:)
      uncached do
        latest_start, latest_end = where(user_id: user.id).pick(Arel.sql("MAX(starts_at)"), Arel.sql("MAX(#{EFFECTIVE_END_SQL})"))
        eligible = ModerationIncident.language_incidents.where(user_id: user.id).where("created_at > ?", now - WINDOW)
        eligible = eligible.where("created_at > ?", latest_start) if latest_start
        eligible = eligible.where("created_at >= ?", latest_end) if latest_end
        return nil if eligible.count < INCIDENTS_THRESHOLD

        repeat = where(user_id: user.id, reason: AUTOMATIC_REASON, created_by_id: nil, lifted_at: nil).exists?
        create!(
          building_id: user.building_id, user: user, starts_at: now,
          ends_at: now + (repeat ? REPEAT_DURATION : FIRST_DURATION), reason: AUTOMATIC_REASON
        )
      end
    rescue ActiveRecord::ActiveRecordError => e
      # Class only: the message of a database error can hold the failing row.
      logger&.error("UserSanction could not be recorded (#{e.class.name})")
      raise PersistenceError, cause: nil
    end
  end

  def effective_ends_at
    [ ends_at, lifted_at ].compact.min
  end

  private

  def ends_at_after_starts_at
    return if starts_at.nil? || ends_at.nil?

    errors.add(:ends_at, "must be after starts_at") unless ends_at > starts_at
  end
end
