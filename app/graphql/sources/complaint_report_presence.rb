# frozen_string_literal: true

module Sources
  class ComplaintReportPresence < GraphQL::Dataloader::Source
    def initialize(reporter_id: nil, pending_only: reporter_id.nil?)
      @reporter_id = reporter_id
      @pending_only = pending_only
    end

    def fetch(complaint_ids)
      scope = ComplaintFlag.where(complaint_id: complaint_ids)
      scope = scope.pending if @pending_only
      ids = if @reporter_id
        ComplaintFlag.without_sql_logging { scope.where(reporter_id: @reporter_id).pluck(:complaint_id) }
      else
        scope.distinct.pluck(:complaint_id)
      end.to_set
      complaint_ids.map { |id| ids.include?(id) }
    end
  end
end
