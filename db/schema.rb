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

ActiveRecord::Schema[8.1].define(version: 2026_12_12_192501) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "raw_payloads", force: :cascade do |t|
    t.bigint "source_run_id", null: false
    t.string "source", null: false
    t.string "endpoint"
    t.string "content_type"
    t.binary "raw_body", null: false
    t.jsonb "payload"
    t.text "parse_error"
    t.string "payload_hash", null: false
    t.integer "http_status"
    t.datetime "fetched_at", null: false
    t.datetime "created_at", null: false
    t.index ["source", "fetched_at"], name: "index_raw_payloads_on_source_and_fetched_at"
    t.index ["source", "payload_hash"], name: "index_raw_payloads_on_source_and_payload_hash"
    t.index ["source_run_id"], name: "index_raw_payloads_on_source_run_id"
  end

  create_table "source_runs", force: :cascade do |t|
    t.string "source", null: false
    t.string "status", default: "running", null: false
    t.datetime "started_at", null: false
    t.datetime "finished_at"
    t.datetime "lease_expires_at"
    t.integer "rows_loaded", default: 0, null: false
    t.string "error_class"
    t.text "error_message"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["id", "source"], name: "index_source_runs_on_id_and_source", unique: true
    t.index ["source", "started_at"], name: "index_source_runs_on_source_and_started_at"
    t.index ["source"], name: "index_source_runs_one_running_per_source", unique: true, where: "((status)::text = 'running'::text)"
    t.check_constraint "finished_at IS NULL OR finished_at >= started_at", name: "source_runs_finished_after_started_check"
    t.check_constraint "rows_loaded >= 0", name: "source_runs_rows_loaded_non_negative_check"
    t.check_constraint "status::text = 'running'::text AND finished_at IS NULL OR (status::text = ANY (ARRAY['succeeded'::character varying, 'failed'::character varying]::text[])) AND finished_at IS NOT NULL", name: "source_runs_status_finished_at_consistency_check"
    t.check_constraint "status::text = ANY (ARRAY['running'::character varying, 'succeeded'::character varying, 'failed'::character varying]::text[])", name: "source_runs_status_check"
  end

  add_foreign_key "raw_payloads", "source_runs", column: ["source_run_id", "source"], primary_key: ["id", "source"], name: "fk_raw_payloads_source_run_and_source"
end
