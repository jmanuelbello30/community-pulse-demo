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
  has_many :status_changes, dependent: :restrict_with_error

  # The prefix avoids clashing with Rails methods such as Complaint.new.
  enum :status, STATUSES, prefix: true, default: :new, validate: true

  normalizes :title, with: ->(title) { title.strip }
  normalizes :description, with: ->(description) { description.strip }

  TITLE_MAX_LENGTH = 150
  DESCRIPTION_MAX_LENGTH = 2000

  # Raised by the public write methods when the acting user is not a resident.
  class ResidentRequiredError < StandardError; end

  validates :title, presence: true, length: { maximum: TITLE_MAX_LENGTH }
  validates :description, presence: true, length: { maximum: DESCRIPTION_MAX_LENGTH }
  validates :supports_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates_community_members :user, :hidden_by

  # The single definition of "visible": hidden complaints never appear in
  # lists, details, searches or support operations.
  scope :visible, -> { where(hidden_at: nil) }
  scope :visible_in, ->(building_id) { visible.where(building_id: building_id) }
  scope :newest_first, -> { order(created_at: :desc, id: :desc) }

  # supports_count is maintained explicitly, never by callbacks: the demo seeds
  # write supports (ComplaintSupport.create!) and the counter themselves, and a
  # callback would count them twice. Therefore every application write of a
  # support MUST go through open_for! or support! so complaint_supports and
  # supports_count change together, inside one transaction.
  class << self
    # Creates a complaint for +author+ and the author's first support in a
    # single transaction. The community comes from the author, the status is
    # new and supports_count ends at 1. Any failure rolls everything back.
    def open_for!(author:, category:, title:, description:, anonymous: false)
      require_resident!(author)

      transaction do
        complaint = create!(
          building_id: author.building_id, user: author, category: category,
          title: title, description: description, anonymous: anonymous
        )
        add_support_from!(complaint, author)
        complaint.reload
      end
    end

    # Adds +by+'s support to a visible complaint of the same community.
    # Repeating a support is a no-op that still succeeds. The complaint row is
    # locked (SELECT ... FOR UPDATE) so concurrent supports of one complaint
    # are serialized; the unique index on complaint_supports is the last guard.
    # Raises ActiveRecord::RecordNotFound when the complaint does not exist, is
    # hidden or belongs to another community. +complaint_id+ must be an Integer.
    def support!(complaint_id:, by:)
      require_resident!(by)
      raise ActiveRecord::RecordNotFound, "Couldn't find Complaint" unless complaint_id.is_a?(Integer)

      transaction do
        complaint = visible_in(by.building_id).lock.find_by(id: complaint_id)
        raise ActiveRecord::RecordNotFound, "Couldn't find Complaint" if complaint.nil?

        add_support_from!(complaint, by)
        complaint.reload
      end
    end

    private

    def require_resident!(user)
      raise ResidentRequiredError, "Only residents can create or support complaints" unless user&.resident?
    end

    # Must run inside the transaction of open_for! or support!. For an existing
    # complaint that transaction also holds the row lock taken by support!.
    def add_support_from!(complaint, user)
      raise "add_support_from! must run inside a transaction" unless lease_connection.transaction_open?
      return if ComplaintSupport.exists?(complaint_id: complaint.id, user_id: user.id)

      ComplaintSupport.create!(complaint: complaint, user: user)
      update_counters(complaint.id, supports_count: 1)
    end
  end
end
