class CreateAiModels < ActiveRecord::Migration[8.1]
  def change
    create_table :ai_models do |t|
      t.references :provider, null: false, foreign_key: true
      t.string :slug, null: false
      t.string :name, null: false
      t.string :api_identifier
      t.string :status, null: false, default: "active"
      t.integer :context_window
      t.integer :max_output_tokens
      t.decimal :tokens_per_second, precision: 10, scale: 2
      t.integer :time_to_first_token_ms
      t.jsonb :capabilities, null: false, default: {}
      t.datetime :last_synced_at

      t.timestamps
    end

    add_index :ai_models, :slug, unique: true
    add_index :ai_models, [ :provider_id, :api_identifier ],
      unique: true,
      where: "api_identifier IS NOT NULL",
      name: "index_ai_models_on_provider_and_api_identifier"

    add_check_constraint :ai_models,
      "slug ~ '^[a-z0-9]+(?:[-_.][a-z0-9]+)*$'",
      name: "ai_models_slug_format_check"
    add_check_constraint :ai_models,
      "status IN ('active', 'preview', 'deprecated', 'retired')",
      name: "ai_models_status_check"
    add_check_constraint :ai_models,
      "context_window IS NULL OR context_window > 0",
      name: "ai_models_context_window_positive_check"
    add_check_constraint :ai_models,
      "max_output_tokens IS NULL OR max_output_tokens > 0",
      name: "ai_models_max_output_tokens_positive_check"
    add_check_constraint :ai_models,
      "tokens_per_second IS NULL OR tokens_per_second > 0",
      name: "ai_models_tokens_per_second_positive_check"
    add_check_constraint :ai_models,
      "time_to_first_token_ms IS NULL OR time_to_first_token_ms > 0",
      name: "ai_models_ttft_ms_positive_check"
    add_check_constraint :ai_models,
      "jsonb_typeof(capabilities) = 'object'",
      name: "ai_models_capabilities_object_check"
  end
end
