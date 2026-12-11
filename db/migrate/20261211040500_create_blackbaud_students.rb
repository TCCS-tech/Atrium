class CreateBlackbaudStudents < ActiveRecord::Migration[8.1]
  def change
    create_table :blackbaud_students do |t|
      t.bigint :bb_id, null: false
      t.string :firstname, null: false
      t.string :lastname, null: false
      t.date :dob
      t.string :email, null: false, default: ""
      t.datetime :archived

      t.timestamps
    end

    add_index :blackbaud_students, :bb_id, unique: true
    add_index :blackbaud_students, :archived
    add_index :blackbaud_students, "LOWER(firstname), LOWER(lastname)", name: "index_blackbaud_students_on_lower_name"
  end
end
