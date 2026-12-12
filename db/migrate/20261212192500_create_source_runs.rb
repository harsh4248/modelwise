class CreateSourceRuns < ActiveRecord::Migration[8.1]
  def change
    create_table :source_runs do |t|
      t.string :source, null: false
      t.string :status, null: false, default: "running"
      t.datetime :started_at, null: false
      t.datetime :finished_at
      t.datetime :lease_expires_at
      t.integer :rows_loaded, null: false, default: 0
      t.string :error_class
      t.text :error_message

      t.timestamps
    end

    add_index :source_runs, [ :source, :started_at ]
    add_index :source_runs, :source,
      unique: true,
      where: "status = 'running'",
      name: "index_source_runs_one_running_per_source"
    add_index :source_runs, [ :id, :source ], unique: true

    add_check_constraint :source_runs,
      "status IN ('running', 'succeeded', 'failed')",
      name: "source_runs_status_check"
    add_check_constraint :source_runs,
      "(status = 'running' AND finished_at IS NULL) OR (status IN ('succeeded', 'failed') AND finished_at IS NOT NULL)",
      name: "source_runs_status_finished_at_consistency_check"
    add_check_constraint :source_runs,
      "finished_at IS NULL OR finished_at >= started_at",
      name: "source_runs_finished_after_started_check"
    add_check_constraint :source_runs,
      "rows_loaded >= 0",
      name: "source_runs_rows_loaded_non_negative_check"
  end
end
