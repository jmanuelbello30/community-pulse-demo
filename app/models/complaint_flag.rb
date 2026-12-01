class ComplaintFlag < ApplicationRecord
  include CommunityMembers

  REASONS = { inappropriate_language: 0, misuse: 1 }.freeze
  STATUSES = { pending: 0, dismissed: 1, upheld: 2 }.freeze
  DECISIONS = { dismiss: :dismissed, uphold_and_hide: :upheld }.freeze

  class AlreadyResolvedError < StandardError; end
  class PersistenceError < StandardError; end

  belongs_to :complaint
  belongs_to :reporter, class_name: "User"
  belongs_to :reviewer, class_name: "User", optional: true

  enum :reason, REASONS, validate: true
  enum :status, STATUSES, validate: true

  validates_community_members :reporter, :reviewer, community: :community_id
  validate :reporter_is_not_author
  validates :reviewer, :resolved_at, absence: true, if: :pending?
  validates :reviewer, :resolved_at, presence: true, unless: :pending?

  def community_id
    complaint&.building_id
  end

  private

  def reporter_is_not_author
    errors.add(:reporter, :own_complaint) if reporter_id && reporter_id == complaint&.user_id
  end
end
