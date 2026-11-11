class CreateModerationIncidents < ActiveRecord::Migration[8.1]
  def change
    # Intentionally has no reference to complaints: incidents are independent
    # of published complaints.
    create_table :moderation_incidents do |t|
      t.references :building, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.string :context, null: false
      t.string :flagged_terms, array: true, default: [], null: false
      t.text :content

      t.timestamps
    end
  end
end
