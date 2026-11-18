class AddUsageEventsReportIndex < ActiveRecord::Migration[8.1]
  # usageStats always filters one community, the participation event types and a
  # created_at range; the existing indexes are single-column.
  def change
    add_index :usage_events, [ :building_id, :event_type, :created_at ], name: "index_usage_events_on_building_type_and_created_at"
  end
end
