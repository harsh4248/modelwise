class CreateBenchmarks < ActiveRecord::Migration[8.1]
  def change
    create_table :benchmarks do |t|
      t.references :ai_model, null: false, foreign_key: true
      t.bigint :source_run_id
      t.bigint :raw_payload_id
      t.string :name, null: false
      t.string :category
      t.decimal :score, precision: 10, scale: 4, null: false
      t.string :unit, null: false
      t.string :source, null: false
      t.date :measured_at, null: false
      t.boolean :is_self_reported, null: false, default: false

      t.timestamps
    end

    add_index :benchmarks, [ :ai_model_id, :name, :source, :measured_at ],
      unique: true,
      name: "index_benchmarks_unique_observation"
    add_index :benchmarks, :name
    add_index :benchmarks, :source_run_id
    add_index :benchmarks, :raw_payload_id

    add_foreign_key :benchmarks, :source_runs,
      column: [ :source_run_id, :source ],
      primary_key: [ :id, :source ],
      name: "fk_benchmarks_source_run_and_source"
    add_foreign_key :benchmarks, :raw_payloads,
      column: [ :raw_payload_id, :source_run_id ],
      primary_key: [ :id, :source_run_id ],
      name: "fk_benchmarks_raw_payload_and_run"

    add_check_constraint :benchmarks,
      "score >= 0",
      name: "benchmarks_score_non_negative_check"
    add_check_constraint :benchmarks,
      "unit IN ('percent', 'ratio', 'elo', 'score')",
      name: "benchmarks_unit_check"
    add_check_constraint :benchmarks,
      "(unit = 'percent' AND score <= 100) OR (unit = 'ratio' AND score <= 1) OR unit IN ('elo', 'score')",
      name: "benchmarks_score_unit_bounds_check"
    add_check_constraint :benchmarks,
      "raw_payload_id IS NULL OR source_run_id IS NOT NULL",
      name: "benchmarks_lineage_consistency_check"
  end
end
