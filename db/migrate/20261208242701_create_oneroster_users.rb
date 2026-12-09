class CreateOnerosterUsers < ActiveRecord::Migration[8.1]
  def change
    create_table :oneroster_users do |t|
      t.string :source_id, null: false
      t.string :role
      t.string :firstname
      t.string :lastname
      t.string :phone
      t.string :status
      t.datetime :date_last_modified
      t.string :agents, array: true, null: false, default: []
      t.datetime :archived

      t.timestamps
    end

    add_index :oneroster_users, :source_id, unique: true
    add_index :oneroster_users, :role
    add_index :oneroster_users, :archived
    add_index :oneroster_users, "LOWER(firstname), LOWER(lastname)", name: "index_oneroster_users_on_lower_name"
    add_index :oneroster_users, :agents, using: :gin
  end
end
