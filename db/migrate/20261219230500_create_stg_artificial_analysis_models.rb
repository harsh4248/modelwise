class CreateStgArtificialAnalysisModels < ActiveRecord::Migration[8.1]
  def change
    create_table :stg_artificial_analysis_models do |t|
      t.bigint :raw_payload_id, null: false
      t.bigint :source_run_id, null: false
      t.string :aa_model_id
      t.string :aa_slug, null: false
      t.string :name, null: false
      t.string :creator_name
      t.date :release_date
      t.decimal :input_price_per_million, precision: 12, scale: 6
      t.decimal :output_price_per_million, precision: 12, scale: 6
      t.decimal :cached_input_price_per_million, precision: 12, scale: 6
      t.decimal :cache_write_price_per_million, precision: 12, scale: 6
      t.decimal :tokens_per_second, precision: 10, scale: 2
      t.integer :time_to_first_token_ms
      t.jsonb :evaluations, null: false, default: {}
      t.datetime :fetched_at, null: false

      t.timestamps
    end

    add_index :stg_artificial_analysis_models, [ :raw_payload_id, :aa_slug ],
      unique: true,
      name: "index_stg_aa_models_on_raw_payload_and_slug"
    add_index :stg_artificial_analysis_models, :aa_slug
    add_index :stg_artificial_analysis_models, :source_run_id

    add_foreign_key :stg_artificial_analysis_models, :raw_payloads,
      column: [ :raw_payload_id, :source_run_id ],
      primary_key: [ :id, :source_run_id ],
      name: "fk_stg_aa_models_raw_payload_and_run"

    add_check_constraint :stg_artificial_analysis_models,
      "input_price_per_million IS NULL OR input_price_per_million >= 0",
      name: "stg_aa_input_price_non_negative_check"
    add_check_constraint :stg_artificial_analysis_models,
      "output_price_per_million IS NULL OR output_price_per_million >= 0",
      name: "stg_aa_output_price_non_negative_check"
    add_check_constraint :stg_artificial_analysis_models,
      "cached_input_price_per_million IS NULL OR cached_input_price_per_million >= 0",
      name: "stg_aa_cached_input_price_non_negative_check"
    add_check_constraint :stg_artificial_analysis_models,
      "cache_write_price_per_million IS NULL OR cache_write_price_per_million >= 0",
      name: "stg_aa_cache_write_price_non_negative_check"
    add_check_constraint :stg_artificial_analysis_models,
      "tokens_per_second IS NULL OR tokens_per_second > 0",
      name: "stg_aa_tokens_per_second_positive_check"
    add_check_constraint :stg_artificial_analysis_models,
      "time_to_first_token_ms IS NULL OR time_to_first_token_ms > 0",
      name: "stg_aa_ttft_ms_positive_check"
    add_check_constraint :stg_artificial_analysis_models,
      "jsonb_typeof(evaluations) = 'object'",
      name: "stg_aa_evaluations_object_check"
  end
end
