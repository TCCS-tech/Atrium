class CreateBlacklistEntries < ActiveRecord::Migration[8.1]
  def change
    create_table :blacklist_entries do |t|
      t.string :firstname, null: false
      t.string :lastname, null: false
      t.date :date_of_birth
      t.string :phone
      t.text :notes
      t.references :created_by, foreign_key: { to_table: :users }

      t.timestamps
    end

    add_index :blacklist_entries, "LOWER(firstname), LOWER(lastname)", name: "index_blacklist_entries_on_lower_name"
  end
end
