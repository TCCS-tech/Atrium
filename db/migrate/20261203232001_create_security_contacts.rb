class CreateSecurityContacts < ActiveRecord::Migration[8.1]
  def change
    create_table :security_contacts do |t|
      t.string :name, null: false
      t.string :phone, null: false
      t.boolean :active, null: false, default: true
      t.references :created_by, foreign_key: { to_table: :users }

      t.timestamps
    end

    add_index :security_contacts, :active
  end
end
