class UsageEvent < ApplicationRecord
  include CommunityMembers

  belongs_to :building
  belongs_to :user

  normalizes :event_type, with: ->(event_type) { event_type.strip }

  validates :event_type, presence: true
  validate :metadata_is_a_hash
  validates_community_members :user

  private

  def metadata_is_a_hash
    errors.add(:metadata, "must be a Hash") unless metadata.is_a?(Hash)
  end
end
