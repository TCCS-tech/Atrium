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

ActiveRecord::Schema[8.1].define(version: 2026_12_15_235500) do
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

  create_table "active_storage_db_files", force: :cascade do |t|
    t.string "ref", null: false
    t.binary "data", null: false
    t.datetime "created_at", null: false
    t.index ["ref"], name: "index_active_storage_db_files_on_ref", unique: true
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

  create_table "blackbaud_relations", force: :cascade do |t|
    t.bigint "bb_id", null: false
    t.string "firstname", null: false
    t.string "lastname", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "lower((firstname)::text), lower((lastname)::text)", name: "index_blackbaud_relations_on_lower_name"
    t.index ["bb_id"], name: "index_blackbaud_relations_on_bb_id", unique: true
    t.index ["firstname", "lastname"], name: "index_blackbaud_relations_on_firstname_and_lastname"
  end

  create_table "blackbaud_student_relations", primary_key: ["relation_bb_id", "student_bb_id"], force: :cascade do |t|
    t.bigint "student_bb_id", null: false
    t.bigint "relation_bb_id", null: false
    t.string "relationship", null: false
    t.boolean "no_contact", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["student_bb_id"], name: "index_blackbaud_student_relations_on_student_bb_id"
  end

  create_table "blackbaud_students", force: :cascade do |t|
    t.bigint "bb_id", null: false
    t.string "firstname", null: false
    t.string "lastname", null: false
    t.datetime "archived"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "grad_year", null: false
    t.index "lower((firstname)::text), lower((lastname)::text)", name: "index_blackbaud_students_on_lower_name"
    t.index ["archived"], name: "index_blackbaud_students_on_archived"
    t.index ["bb_id"], name: "index_blackbaud_students_on_bb_id", unique: true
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

  create_table "oneroster_users", force: :cascade do |t|
    t.string "source_id", null: false
    t.string "role"
    t.string "firstname"
    t.string "lastname"
    t.string "phone"
    t.string "status"
    t.datetime "date_last_modified"
    t.string "agents", default: [], null: false, array: true
    t.datetime "archived"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "lower((firstname)::text), lower((lastname)::text)", name: "index_oneroster_users_on_lower_name"
    t.index ["agents"], name: "index_oneroster_users_on_agents", using: :gin
    t.index ["archived"], name: "index_oneroster_users_on_archived"
    t.index ["role"], name: "index_oneroster_users_on_role"
    t.index ["source_id"], name: "index_oneroster_users_on_source_id", unique: true
  end

  create_table "print_agents", force: :cascade do |t|
    t.string "location", null: false
    t.string "hostname"
    t.string "printer_name"
    t.string "platform"
    t.string "version"
    t.datetime "last_seen_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["location"], name: "index_print_agents_on_location", unique: true
  end

  create_table "print_jobs", force: :cascade do |t|
    t.bigint "visit_id"
    t.string "location", null: false
    t.string "status", default: "pending", null: false
    t.text "error_message"
    t.datetime "claimed_at"
    t.datetime "printed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["location", "status", "created_at"], name: "index_print_jobs_on_location_and_status_and_created_at"
    t.index ["visit_id"], name: "index_print_jobs_on_visit_id"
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

  create_table "solid_queue_batch_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "batch_id", null: false
    t.datetime "created_at", null: false
    t.index ["batch_id"], name: "index_solid_queue_batch_executions_on_batch_id"
    t.index ["job_id"], name: "index_solid_queue_batch_executions_on_job_id", unique: true
  end

  create_table "solid_queue_batches", force: :cascade do |t|
    t.string "active_job_batch_id"
    t.string "description"
    t.text "on_finish"
    t.text "on_success"
    t.text "on_failure"
    t.text "metadata"
    t.integer "total_jobs", default: 0, null: false
    t.integer "completed_jobs", default: 0, null: false
    t.integer "failed_jobs", default: 0, null: false
    t.datetime "enqueued_at"
    t.datetime "finished_at"
    t.datetime "failed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active_job_batch_id"], name: "index_solid_queue_batches_on_active_job_batch_id", unique: true
    t.index ["finished_at"], name: "index_solid_queue_batches_on_finished_at"
  end

  create_table "solid_queue_blocked_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.string "concurrency_key", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.index ["concurrency_key", "priority", "job_id"], name: "index_solid_queue_blocked_executions_for_release"
    t.index ["expires_at", "concurrency_key"], name: "index_solid_queue_blocked_executions_for_maintenance"
    t.index ["job_id"], name: "index_solid_queue_blocked_executions_on_job_id", unique: true
  end

  create_table "solid_queue_claimed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "process_id"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_claimed_executions_on_job_id", unique: true
    t.index ["process_id", "job_id"], name: "index_solid_queue_claimed_executions_on_process_id_and_job_id"
  end

  create_table "solid_queue_failed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.text "error"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_failed_executions_on_job_id", unique: true
  end

  create_table "solid_queue_jobs", force: :cascade do |t|
    t.string "queue_name", null: false
    t.string "class_name", null: false
    t.text "arguments"
    t.integer "priority", default: 0, null: false
    t.string "active_job_id"
    t.datetime "scheduled_at"
    t.datetime "finished_at"
    t.string "concurrency_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "batch_id"
    t.index ["active_job_id"], name: "index_solid_queue_jobs_on_active_job_id"
    t.index ["batch_id"], name: "index_solid_queue_jobs_on_batch_id"
    t.index ["class_name"], name: "index_solid_queue_jobs_on_class_name"
    t.index ["finished_at"], name: "index_solid_queue_jobs_on_finished_at"
    t.index ["queue_name", "finished_at"], name: "index_solid_queue_jobs_for_filtering"
    t.index ["scheduled_at", "finished_at"], name: "index_solid_queue_jobs_for_alerting"
  end

  create_table "solid_queue_pauses", force: :cascade do |t|
    t.string "queue_name", null: false
    t.datetime "created_at", null: false
    t.index ["queue_name"], name: "index_solid_queue_pauses_on_queue_name", unique: true
  end

  create_table "solid_queue_processes", force: :cascade do |t|
    t.string "kind", null: false
    t.datetime "last_heartbeat_at", null: false
    t.bigint "supervisor_id"
    t.integer "pid", null: false
    t.string "hostname"
    t.text "metadata"
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.index ["last_heartbeat_at"], name: "index_solid_queue_processes_on_last_heartbeat_at"
    t.index ["name", "supervisor_id"], name: "index_solid_queue_processes_on_name_and_supervisor_id", unique: true
    t.index ["supervisor_id"], name: "index_solid_queue_processes_on_supervisor_id"
  end

  create_table "solid_queue_ready_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_ready_executions_on_job_id", unique: true
    t.index ["priority", "job_id"], name: "index_solid_queue_poll_all"
    t.index ["queue_name", "priority", "job_id"], name: "index_solid_queue_poll_by_queue"
  end

  create_table "solid_queue_recurring_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "task_key", null: false
    t.datetime "run_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_recurring_executions_on_job_id", unique: true
    t.index ["task_key", "run_at"], name: "index_solid_queue_recurring_executions_on_task_key_and_run_at", unique: true
  end

  create_table "solid_queue_recurring_tasks", force: :cascade do |t|
    t.string "key", null: false
    t.string "schedule", null: false
    t.string "command", limit: 2048
    t.string "class_name"
    t.text "arguments"
    t.string "queue_name"
    t.integer "priority", default: 0
    t.boolean "static", default: true, null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_solid_queue_recurring_tasks_on_key", unique: true
    t.index ["static"], name: "index_solid_queue_recurring_tasks_on_static"
  end

  create_table "solid_queue_scheduled_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "scheduled_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_scheduled_executions_on_job_id", unique: true
    t.index ["scheduled_at", "priority", "job_id"], name: "index_solid_queue_dispatch_all"
  end

  create_table "solid_queue_semaphores", force: :cascade do |t|
    t.string "key", null: false
    t.integer "value", default: 1, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_solid_queue_semaphores_on_expires_at"
    t.index ["key", "value"], name: "index_solid_queue_semaphores_on_key_and_value"
    t.index ["key"], name: "index_solid_queue_semaphores_on_key", unique: true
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
    t.datetime "last_offender_check_at"
    t.index ["email"], name: "index_users_on_email", unique: true, where: "((email IS NOT NULL) AND ((email)::text <> ''::text))"
    t.index ["google_uid"], name: "index_users_on_google_uid", unique: true, where: "((google_uid IS NOT NULL) AND ((google_uid)::text <> ''::text))"
    t.index ["lastname", "firstname"], name: "index_users_on_lastname_and_firstname"
    t.index ["license_number_digest"], name: "index_users_on_license_number_digest"
    t.index ["phone"], name: "index_users_on_unique_phone", unique: true, where: "((phone IS NOT NULL) AND ((phone)::text <> ''::text))"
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
    t.string "oneroster_children", array: true
    t.datetime "auto_checkout_at"
    t.jsonb "blackbaud_students"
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
  add_foreign_key "blackbaud_student_relations", "blackbaud_relations", column: "relation_bb_id", primary_key: "bb_id", on_delete: :cascade
  add_foreign_key "blackbaud_student_relations", "blackbaud_students", column: "student_bb_id", primary_key: "bb_id", on_delete: :cascade
  add_foreign_key "blacklist_entries", "users", column: "created_by_id"
  add_foreign_key "print_jobs", "visits"
  add_foreign_key "security_contacts", "users", column: "created_by_id"
  add_foreign_key "sms_broadcasts", "users", column: "sender_id"
  add_foreign_key "solid_queue_batch_executions", "solid_queue_batches", column: "batch_id", on_delete: :cascade
  add_foreign_key "solid_queue_batch_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_blocked_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_claimed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_failed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_ready_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_recurring_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_scheduled_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "visits", "users", column: "checked_out_by_id"
  add_foreign_key "visits", "users", column: "overridden_by_id"
  add_foreign_key "visits", "users", column: "visitor_id"
end
