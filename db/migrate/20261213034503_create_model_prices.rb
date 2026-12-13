class CreateModelPrices < ActiveRecord::Migration[8.1]
  def change
    enable_extension "btree_gist"

    # Supports composite lineage foreign keys from Core tables back to raw_payloads.
    add_index :raw_payloads, [ :id, :source_run_id ], unique: true

    create_table :model_prices do |t|
      t.references :ai_model, null: false, foreign_key: true
      t.bigint :source_run_id
      t.bigint :raw_payload_id
      t.string :source, null: false
      t.integer :min_prompt_tokens, null: false, default: 0
      t.decimal :input_price_per_million, precision: 12, scale: 6, null: false
      t.decimal :output_price_per_million, precision: 12, scale: 6, null: false
      t.decimal :cached_input_price_per_million, precision: 12, scale: 6
      t.decimal :cache_write_price_per_million, precision: 12, scale: 6
      t.string :currency, null: false, default: "USD"
      t.datetime :effective_from, null: false
      t.datetime :effective_to

      t.timestamps
    end

    add_index :model_prices, [ :ai_model_id, :source, :min_prompt_tokens ],
      unique: true,
      where: "effective_to IS NULL",
      name: "index_model_prices_one_current_per_model_source_tier"
    add_index :model_prices, [ :ai_model_id, :source, :min_prompt_tokens, :effective_from ],
      name: "index_model_prices_lookup_history"
    add_index :model_prices, :source_run_id
    add_index :model_prices, :raw_payload_id

    add_foreign_key :model_prices, :source_runs,
      column: [ :source_run_id, :source ],
      primary_key: [ :id, :source ],
      name: "fk_model_prices_source_run_and_source"
    add_foreign_key :model_prices, :raw_payloads,
      column: [ :raw_payload_id, :source_run_id ],
      primary_key: [ :id, :source_run_id ],
      name: "fk_model_prices_raw_payload_and_run"

    add_check_constraint :model_prices,
      "min_prompt_tokens >= 0",
      name: "model_prices_min_prompt_tokens_non_negative_check"
    add_check_constraint :model_prices,
      "input_price_per_million >= 0",
      name: "model_prices_input_non_negative_check"
    add_check_constraint :model_prices,
      "output_price_per_million >= 0",
      name: "model_prices_output_non_negative_check"
    add_check_constraint :model_prices,
      "cached_input_price_per_million IS NULL OR cached_input_price_per_million >= 0",
      name: "model_prices_cached_input_non_negative_check"
    add_check_constraint :model_prices,
      "cache_write_price_per_million IS NULL OR cache_write_price_per_million >= 0",
      name: "model_prices_cache_write_non_negative_check"
    add_check_constraint :model_prices,
      "currency = 'USD'",
      name: "model_prices_currency_usd_check"
    add_check_constraint :model_prices,
      "effective_to IS NULL OR effective_to > effective_from",
      name: "model_prices_effective_to_after_from_check"
    add_check_constraint :model_prices,
      "raw_payload_id IS NULL OR source_run_id IS NOT NULL",
      name: "model_prices_lineage_consistency_check"

    add_exclusion_constraint :model_prices,
      "ai_model_id WITH =, source WITH =, min_prompt_tokens WITH =, tstzrange(effective_from, effective_to, '[)') WITH &&",
      using: :gist,
      name: "model_prices_no_overlapping_periods"
  end
end
