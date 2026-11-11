class CreateUsageEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :usage_events do |t|
      t.references :building, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.string :event_type, null: false
      t.jsonb :metadata, null: false, default: {}

      t.timestamps

      t.check_constraint "jsonb_typeof(metadata) = 'object'", name: "usage_events_metadata_object_check"
    end
  end
end
