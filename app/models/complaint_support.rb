class ComplaintSupport < ApplicationRecord
  include CommunityMembers

  belongs_to :complaint
  belongs_to :user

  validates :user_id, uniqueness: { scope: :complaint_id }
  validates_community_members :user, community: :community_id

  # A support has no building of its own: it belongs to its complaint's community.
  def community_id
    complaint&.building_id
  end
end
