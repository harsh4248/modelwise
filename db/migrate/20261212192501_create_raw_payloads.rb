class CreateRawPayloads < ActiveRecord::Migration[8.1]
  def change
    create_table :raw_payloads do |t|
      t.bigint :source_run_id, null: false
      t.string :source, null: false
      t.string :endpoint
      t.string :content_type
      t.binary :raw_body, null: false
      t.jsonb :payload
      t.text :parse_error
      t.string :payload_hash, null: false
      t.integer :http_status
      t.datetime :fetched_at, null: false
      t.datetime :created_at, null: false
    end

    add_index :raw_payloads, :source_run_id
    add_index :raw_payloads, [ :source, :fetched_at ]
    add_index :raw_payloads, [ :source, :payload_hash ]

    add_foreign_key :raw_payloads, :source_runs,
      column: [ :source_run_id, :source ],
      primary_key: [ :id, :source ],
      name: "fk_raw_payloads_source_run_and_source"
  end
end
