require "test_helper"

class LicensePhotoCropperTest < ActiveSupport::TestCase
  test "keeps original license_front_image and stores separate cropped badge_photo" do
    visitor = User.create!(firstname: "Photo", lastname: "Tester")

    # Generate a real 400x250 PNG image using Vips
    img = Vips::Image.black(400, 250, bands: 3).add([ 40, 80, 120 ]).cast(:uchar)
    png_bytes = img.write_to_buffer(".png")

    visitor.license_front_image.attach(
      io: StringIO.new(png_bytes),
      filename: "license_front.png",
      content_type: "image/png"
    )

    assert LicensePhotoCropper.crop_and_attach(visitor)

    visitor.reload
    assert visitor.license_front_image.attached?, "Original front license scan should remain stored"
    assert visitor.badge_photo.attached?, "Cropped headshot should be stored"
    assert_not_equal visitor.license_front_image.blob_id, visitor.badge_photo.blob_id
  end

  test "silently attaches generic headshot avatar when cropper service errors" do
    original_adapter = ENV["PHOTO_CROPPER_ADAPTER"]
    original_key = ENV["GEMINI_API_KEY"]
    ENV["PHOTO_CROPPER_ADAPTER"] = "gemini"
    ENV["GEMINI_API_KEY"] = ""

    visitor = User.create!(firstname: "Fallback", lastname: "Visitor")
    img = Vips::Image.black(400, 250, bands: 3).add([ 40, 80, 120 ]).cast(:uchar)
    visitor.license_front_image.attach(
      io: StringIO.new(img.write_to_buffer(".png")),
      filename: "license_front.png",
      content_type: "image/png"
    )

    assert LicensePhotoCropper.crop_and_attach(visitor)

    visitor.reload
    assert visitor.badge_photo.attached?
    assert_equal "generic_headshot.png", visitor.badge_photo.filename.to_s
    assert_equal File.binread(LicensePhotoCropper::GENERIC_AVATAR_PATH), visitor.badge_photo.download
  ensure
    ENV["PHOTO_CROPPER_ADAPTER"] = original_adapter
    ENV["GEMINI_API_KEY"] = original_key
  end

  test "blocks Gemini cropper call and falls back to generic avatar when safety budget is depleted" do
    original_adapter = ENV["PHOTO_CROPPER_ADAPTER"]
    original_key = ENV["GEMINI_API_KEY"]
    original_limit = ENV["GEMINI_MAX_CALLS_PER_DAY"]
    ENV["PHOTO_CROPPER_ADAPTER"] = "gemini"
    ENV["GEMINI_API_KEY"] = "test-gemini-key"
    ENV["GEMINI_MAX_CALLS_PER_DAY"] = "0"

    visitor = User.create!(firstname: "Budget", lastname: "Guard")
    img = Vips::Image.black(400, 250, bands: 3).add([ 40, 80, 120 ]).cast(:uchar)
    visitor.license_front_image.attach(
      io: StringIO.new(img.write_to_buffer(".png")),
      filename: "license_front.png",
      content_type: "image/png"
    )

    called = false
    fake_http = ->(*) { called = true; {} }
    assert LicensePhotoCropper.new(visitor, http_client: fake_http).crop_and_attach

    assert_not called
    visitor.reload
    assert_equal "generic_headshot.png", visitor.badge_photo.filename.to_s
  ensure
    ENV["PHOTO_CROPPER_ADAPTER"] = original_adapter
    ENV["GEMINI_API_KEY"] = original_key
    ENV["GEMINI_MAX_CALLS_PER_DAY"] = original_limit
  end
end
