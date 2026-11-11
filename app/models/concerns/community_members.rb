# Keeps records inside a single community (building). Every user referenced as
# an author or actor must belong to the same building as the record itself.
module CommunityMembers
  extend ActiveSupport::Concern

  class_methods do
    # validates_community_members :user, :created_by
    # validates_community_members :user, community: :community_id
    #
    # `community:` names the method that returns the record's building id.
    def validates_community_members(*associations, community: :building_id)
      validate do
        community_id = public_send(community)

        associations.each do |association|
          member = public_send(association)
          next if member.nil? || community_id.nil?

          unless member.building_id == community_id
            errors.add(association, :different_community, message: "must belong to the same community")
          end
        end
      end
    end
  end
end
