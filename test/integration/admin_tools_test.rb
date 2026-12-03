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
end
