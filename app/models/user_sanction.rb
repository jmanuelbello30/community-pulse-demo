class UserSanction < ApplicationRecord
  include CommunityMembers

  belongs_to :building
  belongs_to :user
  belongs_to :created_by, class_name: "User", optional: true
  belongs_to :lifted_by, class_name: "User", optional: true

  normalizes :reason, with: ->(reason) { reason.strip }

  validates :starts_at, presence: true
  validates :ends_at, presence: true
  validates :reason, presence: true
  validate :ends_at_after_starts_at
  validates_community_members :user, :created_by, :lifted_by

  private

  def ends_at_after_starts_at
    return if starts_at.nil? || ends_at.nil?

    errors.add(:ends_at, "must be after starts_at") unless ends_at > starts_at
  end
end
