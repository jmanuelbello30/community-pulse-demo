class CreateUsers < ActiveRecord::Migration[8.1]
  def change
    create_table :users do |t|
      t.references :building, null: false, foreign_key: true
      t.string :name, null: false
      t.string :email, null: false
      t.string :password_digest, null: false
      t.integer :role, null: false, default: 0
      t.string :unit

      t.timestamps

      t.check_constraint "role IN (0, 1)", name: "users_role_check"
    end
    # Email uniqueness is global and case-insensitive.
    add_index :users, "lower(email)", unique: true, name: "index_users_on_lower_email"
  end
end
