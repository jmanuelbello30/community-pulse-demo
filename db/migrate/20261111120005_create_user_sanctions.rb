class CreateUserSanctions < ActiveRecord::Migration[8.1]
  def change
    create_table :user_sanctions do |t|
      t.references :building, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.datetime :starts_at, null: false
      t.datetime :ends_at, null: false
      t.string :reason, null: false
      t.references :created_by, foreign_key: { to_table: :users }
      t.references :lifted_by, foreign_key: { to_table: :users }
      t.datetime :lifted_at

      t.timestamps

      t.check_constraint "ends_at > starts_at", name: "user_sanctions_period_check"
    end
  end
end
