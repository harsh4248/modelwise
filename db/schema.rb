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

ActiveRecord::Schema[8.1].define(version: 2026_12_19_230500) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "btree_gist"
  enable_extension "pg_catalog.plpgsql"

  create_table "ai_models", force: :cascade do |t|
    t.bigint "provider_id", null: false
    t.string "slug", null: false
    t.string "name", null: false
    t.string "api_identifier"
    t.string "status", default: "active", null: false
    t.integer "context_window"
    t.integer "max_output_tokens"
    t.decimal "tokens_per_second", precision: 10, scale: 2
    t.integer "time_to_first_token_ms"
    t.jsonb "capabilities", default: {}, null: false
    t.datetime "last_synced_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["provider_id", "api_identifier"], name: "index_ai_models_on_provider_and_api_identifier", unique: true, where: "(api_identifier IS NOT NULL)"
    t.index ["provider_id"], name: "index_ai_models_on_provider_id"
    t.index ["slug"], name: "index_ai_models_on_slug", unique: true
    t.check_constraint "context_window IS NULL OR context_window > 0", name: "ai_models_context_window_positive_check"
    t.check_constraint "jsonb_typeof(capabilities) = 'object'::text", name: "ai_models_capabilities_object_check"
    t.check_constraint "max_output_tokens IS NULL OR max_output_tokens > 0", name: "ai_models_max_output_tokens_positive_check"
    t.check_constraint "slug::text ~ '^[a-z0-9]+(?:[-_.][a-z0-9]+)*$'::text", name: "ai_models_slug_format_check"
    t.check_constraint "status::text = ANY (ARRAY['active'::character varying, 'preview'::character varying, 'deprecated'::character varying, 'retired'::character varying]::text[])", name: "ai_models_status_check"
    t.check_constraint "time_to_first_token_ms IS NULL OR time_to_first_token_ms > 0", name: "ai_models_ttft_ms_positive_check"
    t.check_constraint "tokens_per_second IS NULL OR tokens_per_second > 0::numeric", name: "ai_models_tokens_per_second_positive_check"
  end

  create_table "benchmarks", force: :cascade do |t|
    t.bigint "ai_model_id", null: false
    t.bigint "source_run_id"
    t.bigint "raw_payload_id"
    t.string "name", null: false
    t.string "category"
    t.decimal "score", precision: 10, scale: 4, null: false
    t.string "unit", null: false
    t.string "source", null: false
    t.date "measured_at", null: false
    t.boolean "is_self_reported", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ai_model_id", "name", "source", "measured_at"], name: "index_benchmarks_unique_observation", unique: true
    t.index ["ai_model_id"], name: "index_benchmarks_on_ai_model_id"
    t.index ["name"], name: "index_benchmarks_on_name"
    t.index ["raw_payload_id"], name: "index_benchmarks_on_raw_payload_id"
    t.index ["source_run_id"], name: "index_benchmarks_on_source_run_id"
    t.check_constraint "raw_payload_id IS NULL OR source_run_id IS NOT NULL", name: "benchmarks_lineage_consistency_check"
    t.check_constraint "score >= 0::numeric", name: "benchmarks_score_non_negative_check"
    t.check_constraint "unit::text = 'percent'::text AND score <= 100::numeric OR unit::text = 'ratio'::text AND score <= 1::numeric OR (unit::text = ANY (ARRAY['elo'::character varying, 'score'::character varying]::text[]))", name: "benchmarks_score_unit_bounds_check"
    t.check_constraint "unit::text = ANY (ARRAY['percent'::character varying, 'ratio'::character varying, 'elo'::character varying, 'score'::character varying]::text[])", name: "benchmarks_unit_check"
  end

  create_table "model_prices", force: :cascade do |t|
    t.bigint "ai_model_id", null: false
    t.bigint "source_run_id"
    t.bigint "raw_payload_id"
    t.string "source", null: false
    t.integer "min_prompt_tokens", default: 0, null: false
    t.decimal "input_price_per_million", precision: 12, scale: 6, null: false
    t.decimal "output_price_per_million", precision: 12, scale: 6, null: false
    t.decimal "cached_input_price_per_million", precision: 12, scale: 6
    t.decimal "cache_write_price_per_million", precision: 12, scale: 6
    t.string "currency", default: "USD", null: false
    t.datetime "effective_from", null: false
    t.datetime "effective_to"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ai_model_id", "source", "min_prompt_tokens", "effective_from"], name: "index_model_prices_lookup_history"
    t.index ["ai_model_id", "source", "min_prompt_tokens"], name: "index_model_prices_one_current_per_model_source_tier", unique: true, where: "(effective_to IS NULL)"
    t.index ["ai_model_id"], name: "index_model_prices_on_ai_model_id"
    t.index ["raw_payload_id"], name: "index_model_prices_on_raw_payload_id"
    t.index ["source_run_id"], name: "index_model_prices_on_source_run_id"
    t.check_constraint "cache_write_price_per_million IS NULL OR cache_write_price_per_million >= 0::numeric", name: "model_prices_cache_write_non_negative_check"
    t.check_constraint "cached_input_price_per_million IS NULL OR cached_input_price_per_million >= 0::numeric", name: "model_prices_cached_input_non_negative_check"
    t.check_constraint "currency::text = 'USD'::text", name: "model_prices_currency_usd_check"
    t.check_constraint "effective_to IS NULL OR effective_to > effective_from", name: "model_prices_effective_to_after_from_check"
    t.check_constraint "input_price_per_million >= 0::numeric", name: "model_prices_input_non_negative_check"
    t.check_constraint "min_prompt_tokens >= 0", name: "model_prices_min_prompt_tokens_non_negative_check"
    t.check_constraint "output_price_per_million >= 0::numeric", name: "model_prices_output_non_negative_check"
    t.check_constraint "raw_payload_id IS NULL OR source_run_id IS NOT NULL", name: "model_prices_lineage_consistency_check"
    t.exclusion_constraint "ai_model_id WITH =, source WITH =, min_prompt_tokens WITH =, tstzrange(effective_from, effective_to, '[)'::text) WITH &&", using: :gist, name: "model_prices_no_overlapping_periods"
  end

  create_table "providers", force: :cascade do |t|
    t.string "slug", null: false
    t.string "name", null: false
    t.string "website_url"
    t.string "docs_url"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["name"], name: "index_providers_on_name", unique: true
    t.index ["slug"], name: "index_providers_on_slug", unique: true
    t.check_constraint "slug::text ~ '^[a-z0-9]+(?:[-_][a-z0-9]+)*$'::text", name: "providers_slug_format_check"
  end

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
    t.index ["id", "source_run_id"], name: "index_raw_payloads_on_id_and_source_run_id", unique: true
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

  create_table "stg_artificial_analysis_models", force: :cascade do |t|
    t.bigint "raw_payload_id", null: false
    t.bigint "source_run_id", null: false
    t.string "aa_model_id"
    t.string "aa_slug", null: false
    t.string "name", null: false
    t.string "creator_name"
    t.date "release_date"
    t.decimal "input_price_per_million", precision: 12, scale: 6
    t.decimal "output_price_per_million", precision: 12, scale: 6
    t.decimal "cached_input_price_per_million", precision: 12, scale: 6
    t.decimal "cache_write_price_per_million", precision: 12, scale: 6
    t.decimal "tokens_per_second", precision: 10, scale: 2
    t.integer "time_to_first_token_ms"
    t.jsonb "evaluations", default: {}, null: false
    t.datetime "fetched_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["aa_slug"], name: "index_stg_artificial_analysis_models_on_aa_slug"
    t.index ["raw_payload_id", "aa_slug"], name: "index_stg_aa_models_on_raw_payload_and_slug", unique: true
    t.index ["source_run_id"], name: "index_stg_artificial_analysis_models_on_source_run_id"
    t.check_constraint "cache_write_price_per_million IS NULL OR cache_write_price_per_million >= 0::numeric", name: "stg_aa_cache_write_price_non_negative_check"
    t.check_constraint "cached_input_price_per_million IS NULL OR cached_input_price_per_million >= 0::numeric", name: "stg_aa_cached_input_price_non_negative_check"
    t.check_constraint "input_price_per_million IS NULL OR input_price_per_million >= 0::numeric", name: "stg_aa_input_price_non_negative_check"
    t.check_constraint "jsonb_typeof(evaluations) = 'object'::text", name: "stg_aa_evaluations_object_check"
    t.check_constraint "output_price_per_million IS NULL OR output_price_per_million >= 0::numeric", name: "stg_aa_output_price_non_negative_check"
    t.check_constraint "time_to_first_token_ms IS NULL OR time_to_first_token_ms > 0", name: "stg_aa_ttft_ms_positive_check"
    t.check_constraint "tokens_per_second IS NULL OR tokens_per_second > 0::numeric", name: "stg_aa_tokens_per_second_positive_check"
  end

  create_table "stg_openrouter_models", force: :cascade do |t|
    t.bigint "raw_payload_id", null: false
    t.bigint "source_run_id", null: false
    t.string "openrouter_id", null: false
    t.string "canonical_slug"
    t.string "name", null: false
    t.integer "context_window"
    t.integer "max_output_tokens"
    t.decimal "input_price_per_million", precision: 12, scale: 6
    t.decimal "output_price_per_million", precision: 12, scale: 6
    t.decimal "cached_input_price_per_million", precision: 12, scale: 6
    t.decimal "cache_write_price_per_million", precision: 12, scale: 6
    t.jsonb "pricing_tiers", default: [], null: false
    t.jsonb "capabilities", default: {}, null: false
    t.datetime "fetched_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["openrouter_id"], name: "index_stg_openrouter_models_on_openrouter_id"
    t.index ["raw_payload_id", "openrouter_id"], name: "index_stg_openrouter_models_on_raw_payload_and_model", unique: true
    t.index ["source_run_id"], name: "index_stg_openrouter_models_on_source_run_id"
    t.check_constraint "cache_write_price_per_million IS NULL OR cache_write_price_per_million >= 0::numeric", name: "stg_openrouter_cache_write_price_non_negative_check"
    t.check_constraint "cached_input_price_per_million IS NULL OR cached_input_price_per_million >= 0::numeric", name: "stg_openrouter_cached_input_price_non_negative_check"
    t.check_constraint "context_window IS NULL OR context_window > 0", name: "stg_openrouter_context_window_positive_check"
    t.check_constraint "input_price_per_million IS NULL OR input_price_per_million >= 0::numeric", name: "stg_openrouter_input_price_non_negative_check"
    t.check_constraint "jsonb_typeof(capabilities) = 'object'::text", name: "stg_openrouter_capabilities_object_check"
    t.check_constraint "jsonb_typeof(pricing_tiers) = 'array'::text", name: "stg_openrouter_pricing_tiers_array_check"
    t.check_constraint "max_output_tokens IS NULL OR max_output_tokens > 0", name: "stg_openrouter_max_output_tokens_positive_check"
    t.check_constraint "output_price_per_million IS NULL OR output_price_per_million >= 0::numeric", name: "stg_openrouter_output_price_non_negative_check"
  end

  create_table "task_types", force: :cascade do |t|
    t.string "slug", null: false
    t.string "name", null: false
    t.text "description"
    t.integer "typical_input_tokens", null: false
    t.integer "typical_output_tokens", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["name"], name: "index_task_types_on_name", unique: true
    t.index ["slug"], name: "index_task_types_on_slug", unique: true
    t.check_constraint "slug::text ~ '^[a-z0-9]+(?:[-_][a-z0-9]+)*$'::text", name: "task_types_slug_format_check"
    t.check_constraint "typical_input_tokens > 0", name: "task_types_typical_input_tokens_positive_check"
    t.check_constraint "typical_output_tokens > 0", name: "task_types_typical_output_tokens_positive_check"
  end

  add_foreign_key "ai_models", "providers"
  add_foreign_key "benchmarks", "ai_models"
  add_foreign_key "benchmarks", "raw_payloads", column: ["raw_payload_id", "source_run_id"], primary_key: ["id", "source_run_id"], name: "fk_benchmarks_raw_payload_and_run"
  add_foreign_key "benchmarks", "source_runs", column: ["source_run_id", "source"], primary_key: ["id", "source"], name: "fk_benchmarks_source_run_and_source"
  add_foreign_key "model_prices", "ai_models"
  add_foreign_key "model_prices", "raw_payloads", column: ["raw_payload_id", "source_run_id"], primary_key: ["id", "source_run_id"], name: "fk_model_prices_raw_payload_and_run"
  add_foreign_key "model_prices", "source_runs", column: ["source_run_id", "source"], primary_key: ["id", "source"], name: "fk_model_prices_source_run_and_source"
  add_foreign_key "raw_payloads", "source_runs", column: ["source_run_id", "source"], primary_key: ["id", "source"], name: "fk_raw_payloads_source_run_and_source"
  add_foreign_key "stg_artificial_analysis_models", "raw_payloads", column: ["raw_payload_id", "source_run_id"], primary_key: ["id", "source_run_id"], name: "fk_stg_aa_models_raw_payload_and_run"
  add_foreign_key "stg_openrouter_models", "raw_payloads", column: ["raw_payload_id", "source_run_id"], primary_key: ["id", "source_run_id"], name: "fk_stg_openrouter_models_raw_payload_and_run"
end
