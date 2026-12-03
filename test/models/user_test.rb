require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "finds returning visitor by license digest" do
    visitor = User.new(firstname: "Jane", lastname: "Doe", date_of_birth: Date.new(1988, 4, 12))
    visitor.assign_license!(license_number: "D8822110", state: "CA")
    visitor.save!

    found = User.find_from_scan(license_number: "d8822110", license_state: "ca")
    assert_equal visitor, found
  end

  test "normalizes US phone numbers" do
    visitor = User.create!(firstname: "Sam", lastname: "Lee", phone: "(760) 555-0144")
    assert_equal "+17605550144", visitor.phone
  end

  test "Google SSO enforces allowed domain" do
    outside_auth = {
      "uid" => "outside-123",
      "info" => { "email" => "someone@gmail.com", "first_name" => "Outside", "last_name" => "User" }
    }
    assert_nil User.from_google_omniauth(outside_auth)

    school_auth = {
      "uid" => "tccs-123",
      "info" => { "email" => "staff@tccs.org", "first_name" => "School", "last_name" => "Staff" }
    }
    user = User.from_google_omniauth(school_auth)
    assert user.persisted?
    assert user.user?
    assert user.can_access_kiosk?
    assert_not user.can_access_admin?
  end
end
