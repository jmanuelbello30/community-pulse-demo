# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_01_043000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "auth_tokens", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "token_digest", null: false
    t.datetime "expires_at", null: false
    t.datetime "last_used_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_auth_tokens_on_token_digest", unique: true
    t.index ["user_id"], name: "index_auth_tokens_on_user_id"
  end

  create_table "buildings", force: :cascade do |t|
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "categories", force: :cascade do |t|
    t.string "name", null: false
    t.string "slug", null: false
    t.text "keywords", default: [], null: false, array: true
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["slug"], name: "index_categories_on_slug", unique: true
  end

  create_table "complaint_flags", force: :cascade do |t|
    t.bigint "complaint_id", null: false
    t.bigint "reporter_id", null: false
    t.bigint "reviewer_id"
    t.integer "reason", null: false
    t.integer "status", default: 0, null: false
    t.datetime "resolved_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["complaint_id", "reporter_id"], name: "index_complaint_flags_on_complaint_id_and_reporter_id", unique: true
    t.index ["complaint_id"], name: "index_complaint_flags_pending", where: "(status = 0)"
    t.index ["reporter_id"], name: "index_complaint_flags_on_reporter_id"
    t.index ["reviewer_id"], name: "index_complaint_flags_on_reviewer_id"
    t.check_constraint "reason = ANY (ARRAY[0, 1])", name: "complaint_flags_reason_check"
    t.check_constraint "status = 0 AND reviewer_id IS NULL AND resolved_at IS NULL OR (status = ANY (ARRAY[1, 2])) AND reviewer_id IS NOT NULL AND resolved_at IS NOT NULL", name: "complaint_flags_resolution_check"
  end

  create_table "complaint_supports", force: :cascade do |t|
    t.bigint "complaint_id", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["complaint_id", "user_id"], name: "index_complaint_supports_on_complaint_id_and_user_id", unique: true
    t.index ["user_id"], name: "index_complaint_supports_on_user_id"
  end

  create_table "complaints", force: :cascade do |t|
    t.bigint "building_id", null: false
    t.bigint "user_id", null: false
    t.bigint "category_id", null: false
    t.string "title", null: false
    t.text "description", null: false
    t.boolean "anonymous", default: false, null: false
    t.integer "status", default: 0, null: false
    t.integer "supports_count", default: 0, null: false
    t.datetime "resolved_at"
    t.datetime "hidden_at"
    t.bigint "hidden_by_id"
    t.string "hidden_reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.virtual "search_vector", type: :tsvector, as: "(setweight(to_tsvector('spanish'::regconfig, (title)::text), 'A'::\"char\") || setweight(to_tsvector('spanish'::regconfig, description), 'B'::\"char\"))", stored: true
    t.index ["building_id", "category_id"], name: "index_complaints_on_building_id_and_category_id"
    t.index ["building_id", "created_at"], name: "index_complaints_on_building_id_and_created_at"
    t.index ["building_id", "status"], name: "index_complaints_on_building_id_and_status"
    t.index ["category_id"], name: "index_complaints_on_category_id"
    t.index ["hidden_by_id"], name: "index_complaints_on_hidden_by_id"
    t.index ["search_vector"], name: "index_complaints_on_search_vector", using: :gin
    t.index ["user_id"], name: "index_complaints_on_user_id"
    t.check_constraint "status = ANY (ARRAY[0, 1, 2, 3])", name: "complaints_status_check"
    t.check_constraint "supports_count >= 0", name: "complaints_supports_count_check"
  end

  create_table "moderation_incidents", force: :cascade do |t|
    t.bigint "building_id", null: false
    t.bigint "user_id", null: false
    t.string "context", null: false
    t.string "flagged_terms", default: [], null: false, array: true
    t.text "content"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["building_id"], name: "index_moderation_incidents_on_building_id"
    t.index ["user_id"], name: "index_moderation_incidents_on_user_id"
  end

  create_table "status_changes", force: :cascade do |t|
    t.bigint "complaint_id", null: false
    t.bigint "changed_by_id", null: false
    t.integer "from_status", null: false
    t.integer "to_status", null: false
    t.text "note"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "public_resolution", default: false, null: false
    t.index ["changed_by_id"], name: "index_status_changes_on_changed_by_id"
    t.index ["complaint_id"], name: "index_status_changes_on_complaint_id"
    t.check_constraint "NOT public_resolution OR to_status = 3 AND note IS NOT NULL AND note ~ '[^[:space:]]'::text", name: "status_changes_public_resolution_check"
    t.check_constraint "from_status = ANY (ARRAY[0, 1, 2, 3])", name: "status_changes_from_status_check"
    t.check_constraint "to_status = ANY (ARRAY[0, 1, 2, 3])", name: "status_changes_to_status_check"
  end

  create_table "usage_events", force: :cascade do |t|
    t.bigint "building_id", null: false
    t.bigint "user_id", null: false
    t.string "event_type", null: false
    t.jsonb "metadata", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["building_id", "event_type", "created_at"], name: "index_usage_events_on_building_type_and_created_at"
    t.index ["building_id"], name: "index_usage_events_on_building_id"
    t.index ["user_id"], name: "index_usage_events_on_user_id"
    t.check_constraint "jsonb_typeof(metadata) = 'object'::text", name: "usage_events_metadata_object_check"
  end

  create_table "user_sanctions", force: :cascade do |t|
    t.bigint "building_id", null: false
    t.bigint "user_id", null: false
    t.datetime "starts_at", null: false
    t.datetime "ends_at", null: false
    t.string "reason", null: false
    t.bigint "created_by_id"
    t.bigint "lifted_by_id"
    t.datetime "lifted_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["building_id"], name: "index_user_sanctions_on_building_id"
    t.index ["created_by_id"], name: "index_user_sanctions_on_created_by_id"
    t.index ["lifted_by_id"], name: "index_user_sanctions_on_lifted_by_id"
    t.index ["user_id"], name: "index_user_sanctions_on_user_id"
    t.check_constraint "ends_at > starts_at", name: "user_sanctions_period_check"
  end

  create_table "users", force: :cascade do |t|
    t.bigint "building_id", null: false
    t.string "name", null: false
    t.string "email", null: false
    t.string "password_digest", null: false
    t.integer "role", default: 0, null: false
    t.string "unit"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "lower((email)::text)", name: "index_users_on_lower_email", unique: true
    t.index ["building_id"], name: "index_users_on_building_id"
    t.check_constraint "role = ANY (ARRAY[0, 1])", name: "users_role_check"
  end

  add_foreign_key "auth_tokens", "users"
  add_foreign_key "complaint_flags", "complaints"
  add_foreign_key "complaint_flags", "users", column: "reporter_id"
  add_foreign_key "complaint_flags", "users", column: "reviewer_id"
  add_foreign_key "complaint_supports", "complaints"
  add_foreign_key "complaint_supports", "users"
  add_foreign_key "complaints", "buildings"
  add_foreign_key "complaints", "categories"
  add_foreign_key "complaints", "users"
  add_foreign_key "complaints", "users", column: "hidden_by_id"
  add_foreign_key "moderation_incidents", "buildings"
  add_foreign_key "moderation_incidents", "users"
  add_foreign_key "status_changes", "complaints"
  add_foreign_key "status_changes", "users", column: "changed_by_id"
  add_foreign_key "usage_events", "buildings"
  add_foreign_key "usage_events", "users"
  add_foreign_key "user_sanctions", "buildings"
  add_foreign_key "user_sanctions", "users"
  add_foreign_key "user_sanctions", "users", column: "created_by_id"
  add_foreign_key "user_sanctions", "users", column: "lifted_by_id"
  add_foreign_key "users", "buildings"
end
