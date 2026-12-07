require "test_helper"

class ScanTelemetryEventTest < ActionDispatch::IntegrationTest
  test "records scan telemetry from kiosk and displays in admin tools" do
    post dev_login_path(role: "user")

    assert_difference "ScanTelemetryEvent.count", 1 do
      post kiosk_scan_telemetry_index_path,
        params: {
          outcome: "success",
          source: "live_camera",
          location: "elementary",
          duration_ms: 1420,
          camera_ready_ms: 310,
          frames_tried: 8,
          avg_decode_ms: 42,
          last_sharpness: 18.4,
          video_resolution: "1280x720",
          camera_label: "Back Camera",
          decoder_mode: "worker/ArrayBuffer",
          metadata: { page_path: "/kiosk/check_ins/new", standalone_pwa: true }
        },
        headers: { "HTTP_USER_AGENT" => "Mozilla/5.0 (iPad; CPU OS 17_5 like Mac OS X) AppleWebKit/605.1.15 Safari/604.1" },
        as: :json
      assert_response :created
    end

    ev = ScanTelemetryEvent.last
    assert_equal "success", ev.outcome
    assert_equal "iPad 17.5 · Safari", ev.device_summary
    assert_equal 1420, ev.duration_ms
    assert_equal true, ev.metadata["standalone_pwa"]

    post dev_login_path(role: "admin")
    get admin_tools_scan_telemetry_index_path
    assert_response :success
    assert_includes response.body, "iPad 17.5 · Safari"
    assert_includes response.body, "1420 ms"

    delete destroy_all_admin_tools_scan_telemetry_index_path
    assert_redirected_to admin_tools_scan_telemetry_index_path
    assert_equal 0, ScanTelemetryEvent.count
  end

  test "prunes scan telemetry events older than 30 days" do
    old_event = ScanTelemetryEvent.create!(outcome: "success", source: "live_camera", created_at: 31.days.ago)
    recent_event = ScanTelemetryEvent.create!(outcome: "success", source: "live_camera", created_at: 2.days.ago)

    deleted = PruneScanTelemetryJob.perform_now
    assert_equal 1, deleted
    assert_nil ScanTelemetryEvent.find_by(id: old_event.id)
    assert ScanTelemetryEvent.exists?(recent_event.id)
  end
end
