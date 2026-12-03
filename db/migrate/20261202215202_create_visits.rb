class CreateVisits < ActiveRecord::Migration[8.1]
  def change
    create_table :visits do |t|
      t.references :visitor, null: false, foreign_key: { to_table: :users }
      t.string :status, null: false, default: "checked_in"
      t.datetime :checked_in_at
      t.datetime :checked_out_at
      t.string :checkout_method
      t.references :checked_out_by, foreign_key: { to_table: :users }
      t.string :alert_reason
      t.jsonb :alert_details, null: false, default: {}
      t.references :overridden_by, foreign_key: { to_table: :users }
      t.datetime :overridden_at
      t.text :override_note
      t.datetime :badge_printed_at

      t.timestamps
    end

    add_index :visits, :status
    add_index :visits, :checked_in_at
    add_index :visits, [ :visitor_id, :status ]
  end
end
