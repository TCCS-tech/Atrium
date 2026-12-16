require "test_helper"

class BadgePdfGeneratorTest < ActiveSupport::TestCase
  test "renders a valid PDF for a visit" do
    visitor = User.create!(
      firstname: "Sam",
      lastname: "Rivera",
      role: "visitor",
      user_type: "vendor",
      company: "Pacific Electric",
      phone: "760-555-3434"
    )
    visit = Visit.create!(
      visitor: visitor,
      status: "checked_in",
      location: "elementary",
      checked_in_at: Time.zone.now
    )

    pdf = BadgePdfGenerator.render(visit)

    assert pdf.start_with?("%PDF-")
    assert_operator pdf.bytesize, :>, 1000
  end

  test "renders a valid test print PDF without a visit" do
    pdf = BadgePdfGenerator.render_test(location: "gate")

    assert pdf.start_with?("%PDF-")
    assert_operator pdf.bytesize, :>, 1000
  end

  test "renders a pre-rotated 60x86mm portrait PDF for iPad AirPrint" do
    pdf = BadgePdfGenerator.render_test(location: "gate", rotate_for_airprint: true)

    assert pdf.start_with?("%PDF-")
    assert_includes pdf, "/MediaBox [0 0 170.08 243.78]"
  end
end
