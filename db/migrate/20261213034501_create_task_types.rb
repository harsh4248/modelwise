class CreateTaskTypes < ActiveRecord::Migration[8.1]
  def change
    create_table :task_types do |t|
      t.string :slug, null: false
      t.string :name, null: false
      t.text :description
      t.integer :typical_input_tokens, null: false
      t.integer :typical_output_tokens, null: false

      t.timestamps
    end

    add_index :task_types, :slug, unique: true
    add_index :task_types, :name, unique: true

    add_check_constraint :task_types,
      "slug ~ '^[a-z0-9]+(?:[-_][a-z0-9]+)*$'",
      name: "task_types_slug_format_check"
    add_check_constraint :task_types,
      "typical_input_tokens > 0",
      name: "task_types_typical_input_tokens_positive_check"
    add_check_constraint :task_types,
      "typical_output_tokens > 0",
      name: "task_types_typical_output_tokens_positive_check"
  end
end
