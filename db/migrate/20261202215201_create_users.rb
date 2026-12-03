class CreateUsers < ActiveRecord::Migration[8.1]
  def change
    create_table :users do |t|
      t.string :firstname, null: false
      t.string :lastname, null: false
      t.string :phone
      t.string :email
      t.string :company
      t.string :user_type, null: false, default: "guardian"
      t.string :role, null: false, default: "visitor"
      t.string :google_uid
      t.date :date_of_birth
      t.string :license_number_digest
      t.string :license_state

      t.timestamps
    end

    add_index :users, :email, unique: true, where: "email IS NOT NULL AND email <> ''"
    add_index :users, :google_uid, unique: true, where: "google_uid IS NOT NULL AND google_uid <> ''"
    add_index :users, :license_number_digest
    add_index :users, [ :lastname, :firstname ]
    add_index :users, :role
    add_index :users, :user_type
  end
end
