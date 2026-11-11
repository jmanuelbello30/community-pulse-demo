class CreateComplaintSupports < ActiveRecord::Migration[8.1]
  def change
    create_table :complaint_supports do |t|
      # The unique index below already serves lookups by complaint_id.
      t.references :complaint, null: false, foreign_key: true, index: false
      t.references :user, null: false, foreign_key: true

      t.timestamps
    end

    add_index :complaint_supports, [ :complaint_id, :user_id ], unique: true
  end
end
