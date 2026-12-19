class CreateStgOpenrouterModels < ActiveRecord::Migration[8.1]
  def change
    create_table :stg_openrouter_models do |t|
      t.bigint :raw_payload_id, null: false
      t.bigint :source_run_id, null: false
      t.string :openrouter_id, null: false
      t.string :canonical_slug
      t.string :name, null: false
      t.integer :context_window
      t.integer :max_output_tokens
      t.decimal :input_price_per_million, precision: 12, scale: 6
      t.decimal :output_price_per_million, precision: 12, scale: 6
      t.decimal :cached_input_price_per_million, precision: 12, scale: 6
      t.decimal :cache_write_price_per_million, precision: 12, scale: 6
      t.jsonb :pricing_tiers, null: false, default: []
      t.jsonb :capabilities, null: false, default: {}
      t.datetime :fetched_at, null: false

      t.timestamps
    end

    add_index :stg_openrouter_models, [ :raw_payload_id, :openrouter_id ],
      unique: true,
      name: "index_stg_openrouter_models_on_raw_payload_and_model"
    add_index :stg_openrouter_models, :openrouter_id
    add_index :stg_openrouter_models, :source_run_id

    add_foreign_key :stg_openrouter_models, :raw_payloads,
      column: [ :raw_payload_id, :source_run_id ],
      primary_key: [ :id, :source_run_id ],
      name: "fk_stg_openrouter_models_raw_payload_and_run"

    add_check_constraint :stg_openrouter_models,
      "context_window IS NULL OR context_window > 0",
      name: "stg_openrouter_context_window_positive_check"
    add_check_constraint :stg_openrouter_models,
      "max_output_tokens IS NULL OR max_output_tokens > 0",
      name: "stg_openrouter_max_output_tokens_positive_check"
    add_check_constraint :stg_openrouter_models,
      "input_price_per_million IS NULL OR input_price_per_million >= 0",
      name: "stg_openrouter_input_price_non_negative_check"
    add_check_constraint :stg_openrouter_models,
      "output_price_per_million IS NULL OR output_price_per_million >= 0",
      name: "stg_openrouter_output_price_non_negative_check"
    add_check_constraint :stg_openrouter_models,
      "cached_input_price_per_million IS NULL OR cached_input_price_per_million >= 0",
      name: "stg_openrouter_cached_input_price_non_negative_check"
    add_check_constraint :stg_openrouter_models,
      "cache_write_price_per_million IS NULL OR cache_write_price_per_million >= 0",
      name: "stg_openrouter_cache_write_price_non_negative_check"
    add_check_constraint :stg_openrouter_models,
      "jsonb_typeof(pricing_tiers) = 'array'",
      name: "stg_openrouter_pricing_tiers_array_check"
    add_check_constraint :stg_openrouter_models,
      "jsonb_typeof(capabilities) = 'object'",
      name: "stg_openrouter_capabilities_object_check"
  end
end
