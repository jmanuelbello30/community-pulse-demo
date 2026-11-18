class UsageEvent < ApplicationRecord
  include CommunityMembers

  # The only events the application writes (see record!). Other event types
  # stay valid rows, but nothing in the application creates them.
  COMPLAINT_CREATED = "complaint_created".freeze
  COMPLAINT_SUPPORTED = "complaint_supported".freeze
  PARTICIPATION_TYPES = [ COMPLAINT_CREATED, COMPLAINT_SUPPORTED ].freeze

  # Raised when an event could not be recorded. Fixed message and no cause, so a
  # database error never travels with it; and it is not a RecordInvalid, which
  # the mutations would report as a validation problem of the client.
  class RecordingError < StandardError
    def initialize
      super("Could not record the usage event")
    end
  end

  belongs_to :building
  belongs_to :user

  normalizes :event_type, with: ->(event_type) { event_type.strip }

  validates :event_type, presence: true
  validate :metadata_is_a_hash
  validates_community_members :user

  scope :participation, -> { where(event_type: PARTICIPATION_TYPES) }

  class << self
    # Records one successful participation event of +user+'s community. It has
    # no callbacks and accepts nothing else: only the two PARTICIPATION_TYPES,
    # an empty metadata and no complaint reference, so an event never links a
    # resident with a complaint (anonymous ones included).
    #
    # +at+ is the single date of the action, read by the caller after every
    # lock that could make the operation wait. created_at and updated_at do NOT
    # hold the instant of the write: they hold the start of that day in
    # America/Santiago (the same instants ReportPeriod uses as day limits), the
    # day the event is aggregated into. This blurs the exact time; it is not a
    # guarantee of anonymity.
    #
    # Must run inside the transaction of the action: a failure raises
    # RecordingError (no cause) and that transaction rolls the action back.
    def record!(event_type, user:, at:)
      raise ArgumentError, "Unsupported usage event type" unless PARTICIPATION_TYPES.include?(event_type)
      raise ArgumentError, "The date of the action is required" if at.nil?

      day = day_start(at)
      create!(building_id: user.building_id, user: user, event_type: event_type, metadata: {}, created_at: day, updated_at: day)
    rescue ActiveRecord::ActiveRecordError => e
      # Class only: the message of a database error can hold the failing row.
      logger&.error("UsageEvent could not be recorded (#{e.class.name})")
      raise RecordingError, cause: nil
    end

    # Start of the Santiago day of +time+, built like ReportPeriod#starts_at.
    def day_start(time)
      date = ReportPeriod.zone.at(time).to_date
      ReportPeriod.zone.local(date.year, date.month, date.day)
    end
  end

  private

  def metadata_is_a_hash
    errors.add(:metadata, "must be a Hash") unless metadata.is_a?(Hash)
  end
end
