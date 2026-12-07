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

ActiveRecord::Schema[8.1].define(version: 2026_12_07_184101) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "api_usage_logs", force: :cascade do |t|
    t.string "provider", null: false
    t.string "endpoint"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["provider", "created_at"], name: "index_api_usage_logs_on_provider_and_created_at"
  end

  create_table "app_settings", force: :cascade do |t|
    t.string "key", null: false
    t.string "value"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_app_settings_on_key", unique: true
  end

  create_table "blacklist_entries", force: :cascade do |t|
    t.string "firstname", null: false
    t.string "lastname", null: false
    t.date "date_of_birth"
    t.string "phone"
    t.text "notes"
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "lower((firstname)::text), lower((lastname)::text)", name: "index_blacklist_entries_on_lower_name"
    t.index ["created_by_id"], name: "index_blacklist_entries_on_created_by_id"
  end

  create_table "scan_telemetry_events", force: :cascade do |t|
    t.string "outcome", null: false
    t.string "source", default: "live_camera", null: false
    t.string "location"
    t.integer "duration_ms"
    t.integer "camera_ready_ms"
    t.integer "wasm_load_ms"
    t.integer "frames_tried"
    t.integer "avg_decode_ms"
    t.float "last_sharpness"
    t.string "video_resolution"
    t.string "camera_label"
    t.string "decoder_mode"
    t.string "device_summary"
    t.string "user_agent"
    t.string "error_message"
    t.jsonb "metadata", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "index_scan_telemetry_events_on_created_at"
    t.index ["outcome"], name: "index_scan_telemetry_events_on_outcome"
  end

  create_table "security_contacts", force: :cascade do |t|
    t.string "name", null: false
    t.string "phone", null: false
    t.boolean "active", default: true, null: false
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active"], name: "index_security_contacts_on_active"
    t.index ["created_by_id"], name: "index_security_contacts_on_created_by_id"
  end

  create_table "sms_broadcasts", force: :cascade do |t|
    t.bigint "sender_id", null: false
    t.text "message", null: false
    t.integer "recipient_count", default: 0, null: false
    t.string "status", default: "sent", null: false
    t.datetime "sent_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["sender_id"], name: "index_sms_broadcasts_on_sender_id"
    t.index ["sent_at"], name: "index_sms_broadcasts_on_sent_at"
  end

  create_table "users", force: :cascade do |t|
    t.string "firstname", null: false
    t.string "lastname", null: false
    t.string "phone"
    t.string "email"
    t.string "company"
    t.string "user_type", default: "guardian", null: false
    t.string "role", default: "visitor", null: false
    t.string "google_uid"
    t.date "date_of_birth"
    t.string "license_number_digest"
    t.string "license_state"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_users_on_email", unique: true, where: "((email IS NOT NULL) AND ((email)::text <> ''::text))"
    t.index ["google_uid"], name: "index_users_on_google_uid", unique: true, where: "((google_uid IS NOT NULL) AND ((google_uid)::text <> ''::text))"
    t.index ["lastname", "firstname"], name: "index_users_on_lastname_and_firstname"
    t.index ["license_number_digest"], name: "index_users_on_license_number_digest"
    t.index ["role"], name: "index_users_on_role"
    t.index ["user_type"], name: "index_users_on_user_type"
  end

  create_table "visits", force: :cascade do |t|
    t.bigint "visitor_id", null: false
    t.string "status", default: "checked_in", null: false
    t.datetime "checked_in_at"
    t.datetime "checked_out_at"
    t.string "checkout_method"
    t.bigint "checked_out_by_id"
    t.string "alert_reason"
    t.jsonb "alert_details", default: {}, null: false
    t.bigint "overridden_by_id"
    t.datetime "overridden_at"
    t.text "override_note"
    t.datetime "badge_printed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "sex_offender_raw_response", default: {}, null: false
    t.string "location"
    t.string "security_alert_token"
    t.index ["checked_in_at"], name: "index_visits_on_checked_in_at"
    t.index ["checked_out_by_id"], name: "index_visits_on_checked_out_by_id"
    t.index ["location"], name: "index_visits_on_location"
    t.index ["overridden_by_id"], name: "index_visits_on_overridden_by_id"
    t.index ["security_alert_token"], name: "index_visits_on_security_alert_token", unique: true, where: "(security_alert_token IS NOT NULL)"
    t.index ["status"], name: "index_visits_on_status"
    t.index ["visitor_id", "status"], name: "index_visits_on_visitor_id_and_status"
    t.index ["visitor_id"], name: "index_visits_on_visitor_id"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "blacklist_entries", "users", column: "created_by_id"
  add_foreign_key "security_contacts", "users", column: "created_by_id"
  add_foreign_key "sms_broadcasts", "users", column: "sender_id"
  add_foreign_key "visits", "users", column: "checked_out_by_id"
  add_foreign_key "visits", "users", column: "overridden_by_id"
  add_foreign_key "visits", "users", column: "visitor_id"
end
