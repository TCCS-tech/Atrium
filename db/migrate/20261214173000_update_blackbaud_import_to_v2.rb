class UpdateBlackbaudImportToV2 < ActiveRecord::Migration[8.1]
  def change
    remove_column :blackbaud_students, :dob, :date
    remove_column :blackbaud_students, :email, :string, null: false, default: ""
    add_column :blackbaud_students, :grad_year, :integer, null: false, default: 0
    change_column_default :blackbaud_students, :grad_year, from: 0, to: nil

    create_table :blackbaud_relations do |t|
      t.bigint :bb_id, null: false
      t.string :firstname, null: false
      t.string :lastname, null: false

      t.timestamps
    end

    add_index :blackbaud_relations, :bb_id, unique: true
    add_index :blackbaud_relations, [ :firstname, :lastname ]
    add_index :blackbaud_relations, "LOWER(firstname), LOWER(lastname)", name: "index_blackbaud_relations_on_lower_name"

    create_table :blackbaud_student_relations, primary_key: [ :relation_bb_id, :student_bb_id ] do |t|
      t.bigint :student_bb_id, null: false
      t.bigint :relation_bb_id, null: false
      t.string :relationship, null: false
      t.boolean :no_contact, null: false, default: false

      t.timestamps
    end

    add_index :blackbaud_student_relations, :student_bb_id
    add_foreign_key :blackbaud_student_relations, :blackbaud_students, column: :student_bb_id, primary_key: :bb_id, on_delete: :cascade
    add_foreign_key :blackbaud_student_relations, :blackbaud_relations, column: :relation_bb_id, primary_key: :bb_id, on_delete: :cascade
  end
end
