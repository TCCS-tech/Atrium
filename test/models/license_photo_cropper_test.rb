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
end
