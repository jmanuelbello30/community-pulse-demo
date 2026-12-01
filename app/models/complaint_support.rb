class ComplaintSupport < ApplicationRecord
  include CommunityMembers

  belongs_to :complaint
  belongs_to :user

  validates :user_id, uniqueness: { scope: :complaint_id }
  validates_community_members :user, community: :community_id
  validate :supporter_is_not_author

  # A support has no building of its own: it belongs to its complaint's community.
  def community_id
    complaint&.building_id
  end

  private

  def supporter_is_not_author
    return unless complaint

    same_user = user_id ? complaint.user_id == user_id : user && complaint.user == user
    return unless same_user

    errors.add(:user, :own_complaint, message: "cannot support their own complaint")
  end
end
