class CreateStatusChanges < ActiveRecord::Migration[8.1]
  def change
    create_table :status_changes do |t|
      t.references :complaint, null: false, foreign_key: true
      t.references :changed_by, null: false, foreign_key: { to_table: :users }
      # Same values as complaints.status: 0 new, 1 in_review, 2 in_progress, 3 resolved
      t.integer :from_status, null: false
      t.integer :to_status, null: false
      t.text :note

      t.timestamps

      t.check_constraint "from_status IN (0, 1, 2, 3)", name: "status_changes_from_status_check"
      t.check_constraint "to_status IN (0, 1, 2, 3)", name: "status_changes_to_status_check"
    end
  end
end
