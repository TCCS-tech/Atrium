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

  test "a first visit replaces the barcode scanner with front capture on the same form as the profile" do
    AppSetting.set_kiosk_access_code!("frontscan")
    get new_kiosk_check_in_path(code: "frontscan", location: "gate", visitor_type: "vendor")
    assert_response :success
    assert_select "#kiosk-id-scan form[data-barcode-scanner-target=form]:not([data-turbo=false])"
    assert_select "[data-controller=photo-capture]", count: 0

    post kiosk_check_ins_path, as: :turbo_stream, params: {
      scan: { firstname: "Dana", lastname: "Cruz", date_of_birth: "1985-04-20", license_number: "NEW999",
              license_state: "CA", visitor_type: "vendor", location: "secondary" }
    }
    assert_response :success
    assert_turbo_stream action: "replace", target: "kiosk-id-scan" do
      assert_select "main.is-scanning-front[data-photo-capture-auto-capture-url-value=?]", kiosk_license_frame_check_path
      assert_select "section[data-photo-capture-target=flipPrompt]" do
        assert_select "h1[tabindex='-1']", text: "Flip your ID"
        assert_select "button[type=button][data-action=?]", "photo-capture#confirmFlip"
        assert_select "button[type=button][data-action=?]", "photo-capture#skipPhoto"
      end
      assert_select "h1[data-photo-capture-target=frontHeading]", text: "Show the front of your ID"
      assert_select "video#kiosk-front-camera[data-photo-capture-target=video][playsinline][muted]"
      assert_select "canvas[data-photo-capture-target=livePreview]"
      assert_select "form[action=?][enctype='multipart/form-data']", kiosk_registrations_path do
        assert_select "input[name='user[license_front_image]'][type=file]", count: 1
        assert_select "input[name='user[firstname]'][value=Dana]"
        assert_select "input[name='user[date_of_birth]'][value='1985-04-20']"
        assert_select "input[name=license_number][value=NEW999]"
        assert_select "input[name=location][value=gate]"
        assert_select "select[name='user[user_type]'] option[selected][value=vendor]"
      end
    end
  end

  test "the flip prompt follows a barcode redirect but stays off a direct registration" do
    AppSetting.set_kiosk_access_code!("frontscan")
    get new_kiosk_registration_path(code: "frontscan")
    assert_response :success
    assert_select "[data-photo-capture-target=flipPrompt]", count: 0

    post kiosk_check_ins_path, params: { scan: { license_number: "NEW999", license_state: "CA" } }
    assert_redirected_to new_kiosk_registration_path
    follow_redirect!
    assert_select "[data-photo-capture-target=flipPrompt]", count: 1
  end

  test "a returning visitor goes straight to their visit when the scanner submits through Turbo" do
    visitor = User.new(firstname: "Dana", lastname: "Cruz", phone: "7605550158", user_type: "guardian")
    visitor.assign_license!(license_number: "BACK999", state: "CA")
    visitor.save!
    post dev_login_path(role: "user")

    post kiosk_check_ins_path, as: :turbo_stream, params: {
      scan: { license_number: "BACK999", license_state: "CA", location: "gate" }
    }
    assert_redirected_to kiosk_visit_path(visitor.reload.active_visit)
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
