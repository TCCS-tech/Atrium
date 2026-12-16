require "test_helper"

class KioskGuestModeTest < ActionDispatch::IntegrationTest
  test "invalid or missing code cannot access kiosk without signing in" do
    AppSetting.set_kiosk_access_code!("123abc")

    get kiosk_root_path
    assert_redirected_to new_session_path

    get kiosk_root_path(code: "wrong")
    assert_redirected_to new_session_path
  end

  test "valid QR code grants isolated self-serve kiosk access and blocks admin pages" do
    AppSetting.set_kiosk_access_code!("123abc")
    other_visitor = User.create!(firstname: "Other", lastname: "Guest")
    other_visit = Visit.create!(visitor: other_visitor, status: "checked_in", checked_in_at: Time.zone.now)

    # Visitor scans QR code -> /kiosk?code=123abc
    get kiosk_root_path(code: "123abc")
    assert_response :success
    assert_includes response.body, "Self-Serve Visitor Check-In"
    assert_not_includes response.body, "Dashboard"
    assert_not_includes response.body, "Blacklist"

    # Admin pages and login page are blocked and redirect back to /kiosk
    get admin_root_path
    assert_redirected_to kiosk_root_path

    get admin_tools_path
    assert_redirected_to kiosk_root_path

    get new_session_path
    assert_redirected_to kiosk_root_path

    # Guest cannot view another visitor's visit or badge by guessing ID
    get kiosk_visit_path(other_visit)
    assert_redirected_to kiosk_root_path

    get visit_badge_path(other_visit)
    assert_redirected_to kiosk_root_path

    # Guest CAN sign in themselves and view their own visit & badge
    post kiosk_check_ins_path, params: {
      scan: { firstname: "Qr", lastname: "Visitor", date_of_birth: "1982-04-10", visitor_type: "guardian", location: "gate" }
    }
    assert_redirected_to new_kiosk_registration_path

    post kiosk_registrations_path, params: {
      location: "gate",
      user: { phone: "7605550111", user_type: "vendor", company: "Ignored", email: "ignored@example.com" }
    }
    own_visit = Visit.last
    assert_equal "guardian", own_visit.visitor.user_type
    assert_nil own_visit.visitor.email
    assert_nil own_visit.visitor.company
    assert_redirected_to kiosk_visit_path(own_visit)

    get kiosk_visit_path(own_visit)
    assert_response :success
    assert_includes response.body, "Qr Visitor"

    # Rotating or clearing the access code immediately revokes existing guest sessions
    AppSetting.set_kiosk_access_code!("")
    get kiosk_root_path
    assert_redirected_to new_session_path
  end

  test "location query param presets the sign-in location dropdown" do
    AppSetting.set_kiosk_access_code!("123abc")

    get kiosk_root_path(code: "123abc", location: "secondary")
    assert_response :success

    get new_kiosk_check_in_path
    assert_response :success
    assert_includes response.body, 'data-kiosk-location-initial-value="secondary"'
    assert_includes response.body, "<span>Secondary</span>"
    assert_not_includes response.body, "<select"
  end

  test "admin visiting /kiosk?code= never sees the menu or hamburger" do
    AppSetting.set_kiosk_access_code!("123abc")
    post dev_login_path(role: "admin")

    get kiosk_root_path(code: "123abc")
    assert_response :success
    assert_includes response.body, "Self-Serve Visitor Check-In"
    assert_includes response.body, "Admin Sign In"
    assert_not_includes response.body, "navbar-toggler"
    assert_not_includes response.body, "Dashboard"

    # Clicking Admin Sign In exits locked kiosk mode and goes to Admin Dashboard (or login if signed out)
    get new_session_path(staff: 1)
    assert_redirected_to admin_root_path
  end

  test "signed-in kiosk user sees a staff sign out button on the kiosk page and can sign out" do
    post dev_login_path(role: "user")

    get kiosk_root_path
    assert_response :success
    assert_select "form[action='#{session_path}'] input[name='_method'][value='delete']"
    assert_includes response.body, "Staff Sign Out (Lobby Kiosk)"

    delete session_path
    assert_redirected_to new_session_path

    get kiosk_root_path
    assert_redirected_to new_session_path
  end

  test "guest kiosk visitor does not see staff sign out button" do
    AppSetting.set_kiosk_access_code!("123abc")

    get kiosk_root_path(code: "123abc")
    assert_response :success
    assert_select "form[action='#{session_path}']", count: 0
  ensure
    AppSetting.set_kiosk_access_code!(nil)
  end

  test "admin can manage kiosk QR access on /kiosk_admin and open a location in kiosk mode" do
    post dev_login_path(role: "admin")
    admin = User.find_by!(email: "admin@tccs.org")

    get admin_root_path
    assert_response :success
    assert_select "a.nav-link[href='#{kiosk_admin_path}']", text: "Kiosk"

    get kiosk_admin_path
    assert_response :success
    assert_includes response.body, "Kiosk Admin"
    assert_includes response.body, "Self-Serve Kiosk QR Access"
    assert_not_includes response.body, "kiosk-pwa-hide-nav"
    assert_select "a.nav-link.active[href='#{kiosk_admin_path}']", text: "Kiosk"

    patch kiosk_admin_path, params: { kiosk_access_code: "123abc" }
    assert_redirected_to kiosk_admin_path
    assert_equal "123abc", AppSetting.kiosk_access_code

    follow_redirect!
    assert_response :success
    assert_select "[data-controller='qr-code'][data-qr-code-logo-value='/icon-512.png']", count: Visit::LOCATIONS.size
    Visit::LOCATIONS.each do |loc|
      assert_select "form[action='#{enter_kiosk_mode_session_path(location: loc)}'] button[data-turbo-confirm*='Are you sure you want to enter Kiosk Mode']", text: /Open/
    end

    post enter_kiosk_mode_session_path(location: "secondary")
    assert_redirected_to kiosk_root_path(location: "secondary")
    assert_nil session[:user_id]

    follow_redirect!
    assert_response :success
    assert_includes response.body, "Self-Serve Visitor Check-In"
    assert_includes response.body, "Admin Sign In"
    assert_not_includes response.body, "Staff Sign Out"
    assert_not_includes response.body, "navbar-toggler"
    assert_not_includes response.body, "Dashboard"

    get new_kiosk_check_in_path
    assert_response :success
    assert_includes response.body, 'data-kiosk-location-initial-value="secondary"'
    assert_includes response.body, "<span>Secondary</span>"
    assert_not_includes response.body, "<select"

    # Admin pages and root redirect back to kiosk while in kiosk mode
    get admin_root_path
    assert_redirected_to kiosk_root_path

    get kiosk_admin_path
    assert_redirected_to kiosk_root_path

    get admin_tools_path
    assert_redirected_to kiosk_root_path

    get new_session_path
    assert_redirected_to kiosk_root_path

    # Admin's DB role is untouched
    assert admin.reload.admin?

    # Clicking Admin Sign In shows the sign-in screen because the user was signed out
    get new_session_path(staff: 1)
    assert_response :success

    # Signing back in restores normal admin access
    post dev_login_path(role: "admin")
    get admin_root_path
    assert_response :success
  ensure
    AppSetting.set_kiosk_access_code!(nil)
  end

  test "non-admin user cannot access /kiosk_admin" do
    post dev_login_path(role: "user")
    get kiosk_admin_path
    assert_redirected_to kiosk_root_path
  end
end
