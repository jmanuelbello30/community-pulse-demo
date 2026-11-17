class ModerationIncident < ApplicationRecord
  include CommunityMembers

  # Rejected text is kept this long, then only its content is cleared.
  RETENTION_DAYS = 30

  # Contexts written by the complaint publishing flow. Only these incidents
  # count towards a sanction; the list grows only with a deliberate decision.
  LANGUAGE_CONTEXTS = %w[complaint_title complaint_description complaint_title_and_description].freeze

  # Raised when a rejection could not be recorded. Its message is fixed and it
  # has no cause on purpose: the original database error carries the failing
  # row, which includes the rejected text.
  class PersistenceError < StandardError
    def initialize
      super("Could not record the moderation incident")
    end
  end

  belongs_to :building
  belongs_to :user

  normalizes :context, with: ->(context) { context.strip }
  # nil becomes [] so the NOT NULL column never receives NULL.
  normalizes :flagged_terms,
    with: ->(terms) { Array(terms).map { |term| term.to_s.strip.downcase }.reject(&:blank?).uniq },
    apply_to_nil: true

  validates :context, presence: true
  validates_community_members :user

  scope :language_incidents, -> { where(context: LANGUAGE_CONTEXTS) }

  class << self
    # Records one incident for a complaint rejected by the language filter.
    # +match+ is a LanguageFilter::Match. Only the fields that triggered the
    # filter are stored, labeled when both did. The complaint is never linked.
    # Must run inside the transaction that decides the rejection, which commits
    # before the rejection is reported. +at+ fixes created_at: the sanction
    # check uses the same instant, so both share one clock reading.
    def record_rejection!(user:, match:, title:, description:, at: nil)
      texts = { title: title, description: description }.slice(*match.fields)
      content = texts.size == 1 ? texts.values.first : texts.map { |field, text| "#{field}: #{text}" }.join("\n")

      # The content is the rejected text: its INSERT must not reach the SQL log.
      without_sql_logging do
        create!(
          building_id: user.building_id, user: user, context: "complaint_#{match.fields.join('_and_')}",
          flagged_terms: match.terms, content: content, **(at ? { created_at: at, updated_at: at } : {})
        )
      end
    rescue ActiveRecord::ActiveRecordError => e
      # Class only: the message of a database error can hold the failing row.
      logger&.error("ModerationIncident could not be recorded (#{e.class.name})")
      raise PersistenceError, cause: nil
    end

    # Clears the rejected text of incidents created at or before +before+
    # (default: RETENTION_DAYS ago). The rows stay with their user, community,
    # context, flagged terms and date. Safe to repeat: rows already cleared are
    # not touched. Returns the number of incidents cleared.
    def purge_rejected_content!(before: nil)
      before ||= RETENTION_DAYS.days.ago
      where.not(content: nil).where(created_at: ..before).update_all(content: nil, updated_at: Time.current)
    end
  end
end
