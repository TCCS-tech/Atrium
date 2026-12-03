class CreateSmsBroadcasts < ActiveRecord::Migration[8.1]
  def change
    create_table :sms_broadcasts do |t|
      t.references :sender, null: false, foreign_key: { to_table: :users }
      t.text :message, null: false
      t.integer :recipient_count, null: false, default: 0
      t.string :status, null: false, default: "sent"
      t.datetime :sent_at, null: false

      t.timestamps
    end

    add_index :sms_broadcasts, :sent_at
  end
end
