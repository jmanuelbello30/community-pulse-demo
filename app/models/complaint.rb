class Complaint < ApplicationRecord
  include CommunityMembers

  # Explicit integer values shared with StatusChange.
  STATUSES = { new: 0, in_review: 1, in_progress: 2, resolved: 3 }.freeze

  belongs_to :building
  belongs_to :user
  belongs_to :category
  belongs_to :hidden_by, class_name: "User", optional: true

  # Complaints are hidden, never deleted, so their history blocks deletion.
  has_many :complaint_supports, dependent: :restrict_with_error
  has_many :complaint_flags, dependent: :restrict_with_error
  has_many :status_changes, dependent: :restrict_with_error

  # The prefix avoids clashing with Rails methods such as Complaint.new.
  enum :status, STATUSES, prefix: true, default: :new, validate: true

  normalizes :title, with: ->(title) { title.strip }
  normalizes :description, with: ->(description) { description.strip }
  normalizes :hidden_reason, with: ->(reason) { reason.strip }

  TITLE_MAX_LENGTH = 150
  DESCRIPTION_MAX_LENGTH = 2000

  HIDDEN_REASON_MAX_LENGTH = 500
  STATUS_NOTE_MAX_LENGTH = 500

  # Complaints one user may create per calendar day (America/Santiago).
  DAILY_LIMIT = 3

  # Raised by the public write methods when the acting user is not a resident.
  class ResidentRequiredError < StandardError; end

  class OwnComplaintError < StandardError; end
  class PendingOwnReportError < StandardError; end

  class ResolvedError < StandardError; end

  # Raised by open_for! when the author already created DAILY_LIMIT complaints
  # today. +resets_at+ is the start of the next day in America/Santiago.
  class DailyLimitReachedError < StandardError
    attr_reader :limit, :resets_at

    def initialize(limit:, resets_at:)
      @limit = limit
      @resets_at = resets_at
      super("Daily complaint limit reached")
    end
  end

  # Raised by open_for! when the language filter rejects the text. +fields+ lists
  # the fields that triggered it (:title, :description); it never carries the
  # matched expression or the text.
  class LanguageRejectedError < StandardError
    attr_reader :fields, :sanction_ends_at

    # +sanction_ends_at+ is set when this rejection activated a sanction.
    def initialize(fields, sanction_ends_at: nil)
      @fields = fields
      @sanction_ends_at = sanction_ends_at
      super("Complaint text rejected by the language filter")
    end
  end

  # Raised by the administrative write methods when the acting user is not an admin.
  class AdminRequiredError < StandardError; end

  # Raised by the administrative write methods for an unusable reason or note.
  # +details+ maps the GraphQL argument name to Rails error types, for example
  # { "reason" => ["blank"] }.
  class InvalidInputError < StandardError
    attr_reader :details

    def initialize(details)
      @details = details
      super("Invalid administrative input")
    end
  end

  # Result of change_status!. +status_change+ is nil when nothing changed.
  StatusUpdate = Data.define(:complaint, :status_change)

  validates :title, presence: true, length: { maximum: TITLE_MAX_LENGTH }
  validates :description, presence: true, length: { maximum: DESCRIPTION_MAX_LENGTH }
  validates :supports_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :hidden_reason, length: { maximum: HIDDEN_REASON_MAX_LENGTH }
  validate :hidden_fields_present_together
  validates_community_members :user, :hidden_by

  # The single definition of "visible": hidden complaints never appear in
  # lists, details, searches or support operations.
  scope :visible, -> { where(hidden_at: nil) }
  scope :visible_in, ->(building_id) { visible.where(building_id: building_id) }
  scope :newest_first, -> { order(created_at: :desc, id: :desc) }
  scope :matching_search, ->(text) do
    # PostgreSQL text cannot contain NUL; treat it like a word separator.
    text = text&.tr("\0", " ")
    where(Arel.sql("complaints.search_vector @@ plainto_tsquery('pg_catalog.spanish', ?)", text)) if text.present?
  end

  # Administrative views also reach hidden complaints, always inside one community.
  scope :in_community, ->(building_id) { where(building_id: building_id) }
  scope :hidden, -> { where.not(hidden_at: nil) }
  scope :with_pending_reports, ->(pending) do
    ids = ComplaintFlag.pending.select(:complaint_id)
    pending ? where(id: ids) : where.not(id: ids)
  end
  scope :with_visibility, lambda { |visibility|
    case visibility.to_s
    when "visible" then visible
    when "hidden" then hidden
    else all
    end
  }

  # supports_count is maintained explicitly, never by callbacks: the demo seeds
  # write supports (ComplaintSupport.create!) and the counter themselves, and a
  # callback would count them twice. Therefore every application write of a
  # support MUST go through support! so complaint_supports and
  # supports_count change together, inside one transaction.
  class << self
    # Creates a complaint for +author+. The community comes from the author,
    # the status is new and supports_count starts at zero.
    #
    # Order: resident role, text validity (no SQL), then one transaction that
    # locks the author, reads the time once after the lock, checks for an active
    # sanction, then the daily limit, applies the language filter and creates
    # the records. A rejected text records its ModerationIncident and, when it
    # is the third in the window, the sanction; that transaction commits and
    # the rejection is raised afterwards, so neither is rolled back (a failing
    # sanction rolls the incident back too). A published complaint also records
    # its UsageEvent (complaint_created) in that transaction, stamped with the
    # same single time as the complaint; if the event fails, nothing is
    # published. Retrying a createComplaint creates, and counts, another
    # complaint: it is not idempotent. Raises RecordInvalid,
    # UserSanction::ActiveError and DailyLimitReachedError (no incident), and
    # LanguageRejectedError.
    #
    # Lock order of the whole model, never reversed: 1) the user row
    # (FOR NO KEY UPDATE), 2) the complaint row (FOR UPDATE). open_for! takes
    # only 1, the report and administrative writes only 2, support! takes 1 then 2.
    def open_for!(author:, category:, title:, description:, anonymous: false)
      require_resident!(author)

      complaint = new(
        building_id: author.building_id, user: author, category: category,
        title: title, description: description, anonymous: anonymous
      )
      complaint.validate!

      rejection = nil
      sanction = nil
      created = transaction do
        # NO KEY UPDATE serializes this author's creations without blocking the
        # foreign-key checks of their supports, so no lock cycle is possible.
        User.lock("FOR NO KEY UPDATE").find(author.id)
        now = Time.current.floor(6)
        UserSanction.ensure_not_sanctioned!(author, now)
        enforce_daily_limit!(author)

        rejection = LanguageFilter.default.check(title: complaint.title, description: complaint.description)
        if rejection
          ModerationIncident.record_rejection!(user: author, match: rejection, title: complaint.title, description: complaint.description, at: now)
          sanction = UserSanction.escalate_for_language!(user: author, now: now)
          next nil
        end

        complaint.created_at = complaint.updated_at = now
        complaint.save!
        UsageEvent.record!(UsageEvent::COMPLAINT_CREATED, user: author, at: now)
        complaint
      end
      raise LanguageRejectedError.new(rejection.fields, sanction_ends_at: sanction&.effective_ends_at) if rejection

      created
    end

    # Adds +by+'s support to a visible complaint of the same community.
    # Repeating a support is a no-op that still succeeds. The complaint row is
    # locked (SELECT ... FOR UPDATE) so concurrent supports of one complaint
    # are serialized; the unique index on complaint_supports is the last guard.
    # A user under an active sanction cannot support, not even repeat a support:
    # UserSanction::ActiveError, raised before a missing complaint is reported so
    # the answer never depends on the complaint. Takes the user lock first, then
    # the complaint lock (see open_for!), and reads the time once, after both
    # locks, for the sanction check and for the UsageEvent. A new support
    # records complaint_supported in the same transaction; repeating one
    # records nothing. A resident's own pending report blocks only a new
    # support (PendingOwnReportError), checked under the shared complaint lock.
    # Raises ActiveRecord::RecordNotFound when the complaint does not exist, is
    # hidden or belongs to another community, or OwnComplaintError if the
    # visible complaint belongs to the acting resident. +complaint_id+ must be an Integer.
    def support!(complaint_id:, by:)
      require_resident!(by)
      raise ActiveRecord::RecordNotFound, "Couldn't find Complaint" unless complaint_id.is_a?(Integer)

      transaction do
        User.lock("FOR NO KEY UPDATE").find(by.id)
        complaint = visible_in(by.building_id).lock.find_by(id: complaint_id)
        now = Time.current.floor(6)
        UserSanction.ensure_not_sanctioned!(by, now)
        raise ActiveRecord::RecordNotFound, "Couldn't find Complaint" if complaint.nil?
        raise OwnComplaintError, "Authors cannot support their own complaints" if complaint.user_id == by.id

        UsageEvent.record!(UsageEvent::COMPLAINT_SUPPORTED, user: by, at: now) if add_support_from!(complaint, by)
        complaint.reload
      end
    end

    def report!(complaint_id:, reason:, by:)
      require_resident!(by)
      raise ActiveRecord::RecordNotFound unless complaint_id.is_a?(Integer)

      transaction(requires_new: true) do
        complaint = visible_in(by.building_id).lock.find(complaint_id)
        raise OwnComplaintError, "Authors cannot report their own complaints" if complaint.user_id == by.id

        ComplaintFlag.without_sql_logging do
          complaint.complaint_flags.find_or_create_by!(reporter: by) do |flag|
            raise ResolvedError if complaint.status_resolved?

            flag.reason = reason
          end
        end
        complaint
      end
    rescue ActiveRecord::RecordInvalid, ActiveRecord::StatementInvalid => e
      raise_flag_persistence_error(e)
    end

    ReportResolution = Data.define(:report, :complaint)

    def resolve_report!(report_id:, decision:, by:)
      require_admin!(by)
      raise ActiveRecord::RecordNotFound unless report_id.is_a?(Integer)

      status = ComplaintFlag::DECISIONS.fetch(decision.to_sym)
      transaction(requires_new: true) do
        # Find the complaint through the community before locking it. All report
        # writes take the complaint lock first, then read or modify the flag.
        complaint_id = in_community(by.building_id).joins(:complaint_flags)
          .where(complaint_flags: { id: report_id }).pick(:id)
        complaint = lock_in_community!(complaint_id, by)
        report = complaint.complaint_flags.find(report_id)
        raise ComplaintFlag::AlreadyResolvedError unless report.pending?

        now = Time.current.floor(6)
        hide_locked!(complaint, reason: "Denuncia de residente confirmada.", by: by, at: now) if status == :upheld
        ComplaintFlag.without_sql_logging do
          report.update!(status: status, reviewer: by, resolved_at: now)
        end
        ReportResolution.new(report: report, complaint: complaint)
      end
    rescue ActiveRecord::RecordInvalid, ActiveRecord::StatementInvalid => e
      raise_flag_persistence_error(e)
    end

    # Changes the status of a complaint of the admin's community, hidden or not.
    # The complaint row is locked like in support!, so concurrent changes are
    # serialized. Changing to the current status writes nothing. A real change
    # updates the complaint and appends its StatusChange in one transaction,
    # with a single timestamp. Entering resolved requires a public resolution;
    # leaving resolved is forbidden.
    # The arguments are validated after the complaint is located and before the
    # idempotent shortcut, so an invalid note fails even when nothing would change.
    # Raises ActiveRecord::RecordNotFound (missing or other community),
    # AdminRequiredError and InvalidInputError.
    def change_status!(complaint_id:, to:, by:, note: nil)
      require_admin!(by)
      status = to.to_s
      raise ArgumentError, "Unknown status" unless STATUSES.key?(status.to_sym)

      transaction do
        complaint = lock_in_community!(complaint_id, by)
        note = normalize_status_note(note)
        next StatusUpdate.new(complaint: complaint, status_change: nil) if complaint.status == status
        raise ResolvedError if complaint.status_resolved?

        resolving = status == "resolved"
        raise InvalidInputError.new("note" => [ "blank" ]) if resolving && note.nil?

        now = Time.current
        from_status = complaint.status
        complaint.update!(status: status, resolved_at: (now if resolving), updated_at: now)
        # The note is free text: its INSERT must not reach the SQL log.
        change = without_sql_logging do
          StatusChange.create!(
            complaint: complaint, changed_by: by, from_status: from_status, to_status: status,
            note: note, public_resolution: resolving, created_at: now, updated_at: now
          )
        end
        StatusUpdate.new(complaint: complaint, status_change: change)
      end
    end

    # Hides a complaint of the admin's community, keeping its status, supports
    # and history. Hiding a hidden complaint succeeds and keeps the original
    # reason, actor and date. Takes the same row lock as support!, so a support
    # and a hide on one complaint are ordered: whichever commits first wins.
    def hide!(complaint_id:, reason:, by:)
      require_admin!(by)

      transaction do
        complaint = lock_in_community!(complaint_id, by)
        hide_locked!(complaint, reason: reason, by: by, at: Time.current)
      end
    end

    # Makes a hidden complaint visible again. Restoring a visible one succeeds
    # without changes.
    def restore!(complaint_id:, by:)
      require_admin!(by)

      transaction do
        complaint = lock_in_community!(complaint_id, by)
        next complaint if complaint.hidden_at.nil?

        complaint.update!(hidden_at: nil, hidden_by: nil, hidden_reason: nil)
        complaint
      end
    end

    private

    def hide_locked!(complaint, reason:, by:, at:)
      reason = normalize_hidden_reason(reason)
      return complaint if complaint.hidden_at.present?

      # The reason is free text: its UPDATE must not reach the SQL log.
      without_sql_logging { complaint.update!(hidden_at: at, hidden_by: by, hidden_reason: reason) }
      complaint
    end

    def raise_flag_persistence_error(error)
      # A failed SQL statement can include the row, including private IDs.
      logger&.error("Complaint report write failed (#{error.class.name})")
      raise ComplaintFlag::PersistenceError, "Could not save complaint report", cause: nil
    end

    # Counts every complaint the author created today, hidden or resolved ones
    # included. The day is a calendar day in America/Santiago taken from the
    # current time, which callers read after locking the author; its limits come
    # from ReportPeriod, which does not assume 24-hour days.
    def enforce_daily_limit!(author)
      date = ReportPeriod.zone.at(Time.current).to_date
      period = ReportPeriod.new(from: date, to: date, today: date)
      return if where(user_id: author.id, created_at: period.range).count < DAILY_LIMIT

      raise DailyLimitReachedError.new(limit: DAILY_LIMIT, resets_at: period.ends_before)
    end

    def require_admin!(user)
      raise AdminRequiredError, "Only administrators can manage complaints" unless user&.admin?
    end

    # Hidden complaints included. The community comes from the acting admin.
    def lock_in_community!(complaint_id, admin)
      raise ActiveRecord::RecordNotFound, "Couldn't find Complaint" unless complaint_id.is_a?(Integer)

      in_community(admin.building_id).lock.find_by(id: complaint_id) ||
        raise(ActiveRecord::RecordNotFound, "Couldn't find Complaint")
    end

    def normalize_hidden_reason(reason)
      reason = reason.to_s.strip
      raise InvalidInputError.new("reason" => [ "blank" ]) if reason.empty?
      raise InvalidInputError.new("reason" => [ "too_long" ]) if reason.length > HIDDEN_REASON_MAX_LENGTH

      reason
    end

    # Blank becomes nil.
    def normalize_status_note(note)
      note = note&.strip.presence
      raise InvalidInputError.new("note" => [ "too_long" ]) if note && note.length > STATUS_NOTE_MAX_LENGTH

      note
    end

    def require_resident!(user)
      raise ResidentRequiredError, "Only residents can create, support or report complaints" unless user&.resident?
    end

    # Must run inside the transaction of support!, with the complaint row locked.
    # Returns true when it added the support and false when it already existed.
    def add_support_from!(complaint, user)
      raise "add_support_from! must run inside a transaction" unless lease_connection.transaction_open?
      return false if ComplaintSupport.exists?(complaint_id: complaint.id, user_id: user.id)
      raise ResolvedError if complaint.status_resolved?

      pending_own_report = ComplaintFlag.without_sql_logging do
        ComplaintFlag.uncached { complaint.complaint_flags.pending.exists?(reporter_id: user.id) }
      end
      raise PendingOwnReportError if pending_own_report

      ComplaintSupport.create!(complaint: complaint, user: user)
      update_counters(complaint.id, supports_count: 1)
      true
    end
  end

  private

  # The hiding data describes one state: hidden_at, hidden_by and hidden_reason
  # are all present or all absent.
  def hidden_fields_present_together
    present = { hidden_at: hidden_at, hidden_by: hidden_by_id, hidden_reason: hidden_reason }.select { |_, value| value.present? }
    return if present.empty? || present.size == 3

    (%i[hidden_at hidden_by hidden_reason] - present.keys).each { |attribute| errors.add(attribute, :blank) }
  end
end
