class CreateProviders < ActiveRecord::Migration[8.1]
  def change
    create_table :providers do |t|
      t.string :slug, null: false
      t.string :name, null: false
      t.string :website_url
      t.string :docs_url

      t.timestamps
    end

    add_index :providers, :slug, unique: true
    add_index :providers, :name, unique: true

    add_check_constraint :providers,
      "slug ~ '^[a-z0-9]+(?:[-_][a-z0-9]+)*$'",
      name: "providers_slug_format_check"
  end
end
