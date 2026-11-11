class CreateComplaints < ActiveRecord::Migration[8.1]
  def change
    create_table :complaints do |t|
      # No standalone building_id index: the composite indexes below cover it.
      t.references :building, null: false, foreign_key: true, index: false
      t.references :user, null: false, foreign_key: true
      t.references :category, null: false, foreign_key: true
      t.string :title, null: false
      t.text :description, null: false
      t.boolean :anonymous, null: false, default: false
      # 0 new, 1 in_review, 2 in_progress, 3 resolved
      t.integer :status, null: false, default: 0
      t.integer :supports_count, null: false, default: 0
      t.datetime :resolved_at
      t.datetime :hidden_at
      t.references :hidden_by, foreign_key: { to_table: :users }
      t.string :hidden_reason
      # Populated by the search increment; nullable until then.
      t.tsvector :search_vector

      t.timestamps

      t.check_constraint "status IN (0, 1, 2, 3)", name: "complaints_status_check"
      t.check_constraint "supports_count >= 0", name: "complaints_supports_count_check"
    end

    add_index :complaints, :search_vector, using: :gin
    add_index :complaints, [ :building_id, :category_id ]
    add_index :complaints, [ :building_id, :status ]
    add_index :complaints, [ :building_id, :created_at ]
  end
end
