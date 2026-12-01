class AddPublicResolutionToStatusChanges < ActiveRecord::Migration[8.1]
  def change
    add_column :status_changes, :public_resolution, :boolean, default: false, null: false
    add_check_constraint :status_changes,
      "NOT public_resolution OR (to_status = 3 AND note IS NOT NULL AND note ~ '[^[:space:]]')",
      name: "status_changes_public_resolution_check"
  end
end
