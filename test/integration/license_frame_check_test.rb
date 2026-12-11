require "test_helper"

class LicenseFrameCheckTest < ActionDispatch::IntegrationTest
  setup do
    @orig_env = {
      "GEMINI_API_KEY" => ENV["GEMINI_API_KEY"],
      "AUTO_CAPTURE_ENABLED" => ENV["AUTO_CAPTURE_ENABLED"],
      "AUTO_CAPTURE_ADAPTER" => ENV["AUTO_CAPTURE_ADAPTER"]
    }
    ENV["GEMINI_API_KEY"] = ""
    ENV["AUTO_CAPTURE_ENABLED"] = "true"
    ENV["AUTO_CAPTURE_ADAPTER"] = "mock"
  end

  teardown do
    @orig_env.each { |k, v| ENV[k] = v }
  end

  test "requires kiosk access" do
    AppSetting.set_kiosk_access_code!("secret99")

    post kiosk_license_frame_check_path, as: :json
    assert_redirected_to new_session_path
  end

  test "evaluates uploaded frame for signed-in kiosk user without emitting Set-Cookie" do
    post dev_login_path(role: "user")

    img = Vips::Image.black(200, 120, bands: 3).add([ 50, 80, 110 ]).cast(:uchar)
    tempfile = Tempfile.new([ "frame", ".jpg" ])
    tempfile.binmode
    tempfile.write(img.write_to_buffer(".jpg"))
    tempfile.rewind

    uploaded = Rack::Test::UploadedFile.new(tempfile.path, "image/jpeg")

    post kiosk_license_frame_check_path, params: { frame: uploaded }
    assert_response :success
    assert_nil response.headers["Set-Cookie"]

    body = JSON.parse(response.body)
    assert_equal true, body["ready"]
    assert_equal "ready", body["hint"]
    assert_equal false, body["disabled"]
  ensure
    tempfile&.close!
  end

  test "works in QR guest mode" do
    AppSetting.set_kiosk_access_code!("guestcode1")
    get kiosk_root_path(code: "guestcode1")
    assert_response :success

    img = Vips::Image.black(200, 120, bands: 3).add([ 50, 80, 110 ]).cast(:uchar)
    tempfile = Tempfile.new([ "guest_frame", ".jpg" ])
    tempfile.binmode
    tempfile.write(img.write_to_buffer(".jpg"))
    tempfile.rewind

    uploaded = Rack::Test::UploadedFile.new(tempfile.path, "image/jpeg")

    post kiosk_license_frame_check_path, params: { frame: uploaded }
    assert_response :success
    assert_equal true, JSON.parse(response.body)["ready"]
  ensure
    tempfile&.close!
  end

  test "rejects missing or non-image frame with 422" do
    post dev_login_path(role: "user")

    post kiosk_license_frame_check_path, params: { frame: "not-a-file" }
    assert_response :unprocessable_entity
    assert_equal false, JSON.parse(response.body)["ready"]
  end

  test "returns disabled when evaluator is unavailable" do
    ENV["AUTO_CAPTURE_ADAPTER"] = nil
    ENV["GEMINI_API_KEY"] = ""

    post dev_login_path(role: "user")
    post kiosk_license_frame_check_path

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal false, body["ready"]
    assert_equal true, body["disabled"]
  end
end
