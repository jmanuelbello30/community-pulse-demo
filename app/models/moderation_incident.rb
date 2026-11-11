class ModerationIncident < ApplicationRecord
  include CommunityMembers

  belongs_to :building
  belongs_to :user

  normalizes :context, with: ->(context) { context.strip }
  # nil becomes [] so the NOT NULL column never receives NULL.
  normalizes :flagged_terms,
    with: ->(terms) { Array(terms).map { |term| term.to_s.strip.downcase }.reject(&:blank?).uniq },
    apply_to_nil: true

  validates :context, presence: true
  validates_community_members :user
end
