module Sources
  class ComplaintResolution < GraphQL::Dataloader::Source
    def fetch(complaint_ids)
      notes = StatusChange.where(complaint_id: complaint_ids, public_resolution: true, to_status: :resolved)
        .order(:created_at, :id).pluck(:complaint_id, :note).to_h
      complaint_ids.map { |id| notes[id] }
    end
  end
end
