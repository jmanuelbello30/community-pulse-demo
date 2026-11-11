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

  validates :title, presence: true
  validates :description, presence: true
  validates :supports_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates_community_members :user, :hidden_by
end
