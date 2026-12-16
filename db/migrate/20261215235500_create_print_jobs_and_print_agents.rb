class CreatePrintJobsAndPrintAgents < ActiveRecord::Migration[8.1]
  def change
    create_table :print_jobs do |t|
      t.references :visit, foreign_key: true
      t.string :location, null: false
      t.string :status, null: false, default: "pending"
      t.text :error_message
      t.datetime :claimed_at
      t.datetime :printed_at

      t.timestamps
    end

    add_index :print_jobs, [ :location, :status, :created_at ]

    create_table :print_agents do |t|
      t.string :location, null: false
      t.string :hostname
      t.string :printer_name
      t.string :platform
      t.string :version
      t.datetime :last_seen_at, null: false

      t.timestamps
    end

    add_index :print_agents, :location, unique: true
  end
end
