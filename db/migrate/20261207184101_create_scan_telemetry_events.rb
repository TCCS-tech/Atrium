class CreateScanTelemetryEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :scan_telemetry_events do |t|
      t.string :outcome, null: false
      t.string :source, null: false, default: "live_camera"
      t.string :location
      t.integer :duration_ms
      t.integer :camera_ready_ms
      t.integer :wasm_load_ms
      t.integer :frames_tried
      t.integer :avg_decode_ms
      t.float :last_sharpness
      t.string :video_resolution
      t.string :camera_label
      t.string :decoder_mode
      t.string :device_summary
      t.string :user_agent
      t.string :error_message
      t.jsonb :metadata, null: false, default: {}

      t.timestamps
    end

    add_index :scan_telemetry_events, :created_at
    add_index :scan_telemetry_events, :outcome
  end
end
