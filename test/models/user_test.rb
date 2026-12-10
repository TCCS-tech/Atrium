require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "finds returning visitor by license digest" do
    visitor = User.new(firstname: "Jane", lastname: "Doe", date_of_birth: Date.new(1988, 4, 12))
    visitor.assign_license!(license_number: "D8822110", state: "CA")
    visitor.save!

    found = User.find_from_scan(license_number: "d8822110", license_state: "ca")
    assert_equal visitor, found
  end

  test "normalizes US phone numbers and enforces uniqueness" do
    visitor = User.create!(firstname: "Sam", lastname: "Lee", phone: "(760) 555-0144")
    assert_equal "+17605550144", visitor.phone

    duplicate = User.new(firstname: "Other", lastname: "Person", phone: "760-555-0144")
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:phone], "has already been taken"

    # Multiple users with blank/nil phone are still allowed (e.g. staff accounts)
    staff_1 = User.create!(firstname: "Staff", lastname: "One", phone: "")
    staff_2 = User.create!(firstname: "Staff", lastname: "Two", phone: nil)
    assert staff_1.persisted?
    assert staff_2.persisted?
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
    assert user.visitor?
    assert_not user.can_access_kiosk?
    assert_not user.can_access_admin?

    # Pre-registered admin gets admin role when signing in via Google SSO
    pre_added = User.create!(firstname: "Pre", lastname: "Admin", email: "newadmin@tccs.org", role: "admin", user_type: "employee")
    admin_auth = {
      "uid" => "tccs-admin-456",
      "info" => { "email" => "newadmin@tccs.org", "first_name" => "Pre", "last_name" => "Admin" }
    }
    matched = User.from_google_omniauth(admin_auth)
    assert_equal pre_added.id, matched.id
    assert matched.admin?
    assert_equal "tccs-admin-456", matched.google_uid
  end
end
