class CreateComplaintFlags < ActiveRecord::Migration[8.1]
  def change
    create_table :complaint_flags do |t|
      t.references :complaint, null: false, foreign_key: true, index: false
      t.references :reporter, null: false, foreign_key: { to_table: :users }
      t.references :reviewer, foreign_key: { to_table: :users }
      t.integer :reason, null: false
      t.integer :status, null: false, default: 0
      t.datetime :resolved_at
      t.timestamps

      t.index [ :complaint_id, :reporter_id ], unique: true
      t.index :complaint_id, where: "status = 0", name: "index_complaint_flags_pending"
      t.check_constraint "reason IN (0, 1)", name: "complaint_flags_reason_check"
      t.check_constraint <<~SQL.squish, name: "complaint_flags_resolution_check"
        (status = 0 AND reviewer_id IS NULL AND resolved_at IS NULL) OR
        (status IN (1, 2) AND reviewer_id IS NOT NULL AND resolved_at IS NOT NULL)
      SQL
    end
  end
end
