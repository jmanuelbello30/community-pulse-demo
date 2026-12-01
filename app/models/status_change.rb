class StatusChange < ApplicationRecord
  include CommunityMembers

  belongs_to :complaint
  belongs_to :changed_by, class_name: "User"

  enum :from_status, Complaint::STATUSES, prefix: :from, validate: true
  enum :to_status, Complaint::STATUSES, prefix: :to, validate: true

  validates :from_status, presence: true
  validates :to_status, presence: true
  validates :note, length: { maximum: Complaint::STATUS_NOTE_MAX_LENGTH }
  validates :note, presence: true, if: :public_resolution?
  validates :to_status, inclusion: { in: [ "resolved" ] }, if: :public_resolution?
  validates_community_members :changed_by, community: :community_id

  # A status change belongs to its complaint's community.
  def community_id
    complaint&.building_id
  end
end
