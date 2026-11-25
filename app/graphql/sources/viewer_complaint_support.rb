# frozen_string_literal: true

module Sources
  class ViewerComplaintSupport < GraphQL::Dataloader::Source
    def initialize(user_id)
      @user_id = user_id
    end

    def fetch(complaint_ids)
      supported_ids = ComplaintSupport.where(user_id: @user_id, complaint_id: complaint_ids).pluck(:complaint_id).to_set
      complaint_ids.map { |id| supported_ids.include?(id) }
    end
  end
end
