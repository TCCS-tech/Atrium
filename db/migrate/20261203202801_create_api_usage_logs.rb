class CreateApiUsageLogs < ActiveRecord::Migration[8.1]
  def change
    create_table :api_usage_logs do |t|
      t.string :provider, null: false
      t.string :endpoint

      t.timestamps
    end

    add_index :api_usage_logs, [ :provider, :created_at ]
  end
end
