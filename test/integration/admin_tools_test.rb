require "test_helper"

class AdminToolsTest < ActionDispatch::IntegrationTest
  test "kiosk user cannot access admin tools" do
    post dev_login_path(role: "user")
    get admin_tools_path
    assert_redirected_to kiosk_root_path
  end

  test "admin can use id scan tester, photo cropper dry-run, and screening dry-run without DB writes" do
    post dev_login_path(role: "admin")

    get admin_tools_path
    assert_response :success
    assert_includes response.body, "Admin Diagnostic"

    get admin_tools_id_scan_path
    assert_response :success
    assert_includes response.body, "ID Barcode Scanner Tester"

    get admin_tools_photo_crop_path
    assert_response :success

    img = Vips::Image.black(320, 200, bands: 3).add([ 60, 90, 140 ]).cast(:uchar)
    tempfile = Tempfile.new([ "license_test", ".png" ])
    tempfile.binmode
    tempfile.write(img.write_to_buffer(".png"))
    tempfile.rewind

    uploaded = Rack::Test::UploadedFile.new(tempfile.path, "image/png")

    assert_no_difference [ "User.count", "Visit.count", "ActiveStorage::Blob.count" ] do
      post admin_tools_photo_crop_path, params: { photo: uploaded }
      assert_response :success
      assert_includes response.body, "Crop Result"
    end

    assert_no_difference [ "User.count", "Visit.count" ] do
      post admin_tools_screening_path, params: { firstname: "Test", lastname: "Offender" }
      assert_response :success
      assert_includes response.body, "FLAGGED"
    end
  ensure
    tempfile&.close!
  end

  test "admin can update and reset the photo cropper prompt in AppSetting" do
    post dev_login_path(role: "admin")

    assert_equal AppSetting::DEFAULT_PHOTO_CROPPER_PROMPT, AppSetting.photo_cropper_prompt

    custom_prompt = "Find the main driver headshot and return JSON with ymin, xmin, ymax, xmax."
    patch admin_tools_photo_crop_path, params: { prompt: custom_prompt }
    assert_redirected_to admin_tools_photo_crop_path
    assert_equal custom_prompt, AppSetting.photo_cropper_prompt

    follow_redirect!
    assert_response :success
    assert_includes response.body, custom_prompt

    patch admin_tools_photo_crop_path, params: { reset: "1" }
    assert_redirected_to admin_tools_photo_crop_path
    assert_equal AppSetting::DEFAULT_PHOTO_CROPPER_PROMPT, AppSetting.photo_cropper_prompt
  end

  test "admin can update Offenders.io recheck interval in settings" do
    post dev_login_path(role: "admin")

    patch admin_tools_settings_path, params: { sex_offender_recheck_days: "90" }
    assert_redirected_to admin_tools_path
    assert_equal 90, AppSetting.sex_offender_recheck_days

    patch admin_tools_settings_path, params: { sex_offender_recheck_days: "0" }
    assert_redirected_to admin_tools_path
    assert_equal 0, AppSetting.sex_offender_recheck_days
  ensure
    AppSetting.set_sex_offender_recheck_days!(AppSetting::DEFAULT_SEX_OFFENDER_RECHECK_DAYS)
  end

  test "admin tools renders kiosk QR codes with the Tri-City cross logo" do
    post dev_login_path(role: "admin")
    AppSetting.set_kiosk_access_code!("123abc")

    get admin_tools_path
    assert_response :success
    assert_select "[data-controller='qr-code'][data-qr-code-logo-value='/icon-512.png']", count: Visit::LOCATIONS.size
  ensure
    AppSetting.set_kiosk_access_code!(nil)
  end
end
