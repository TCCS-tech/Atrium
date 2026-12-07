require "test_helper"

class KioskAndAdminFlowTest < ActionDispatch::IntegrationTest
  test "unauthenticated users are redirected to login" do
    get kiosk_root_path
    assert_redirected_to new_session_path

    get admin_root_path
    assert_redirected_to new_session_path
  end

  test "kiosk user can access kiosk but cannot access admin" do
    post dev_login_path(role: "user")
    assert_redirected_to kiosk_root_path

    get kiosk_root_path
    assert_response :success

    get admin_root_path
    assert_redirected_to kiosk_root_path
  end

  test "returning visitor check-in, badge print, and kiosk self sign-out" do
    visitor = User.new(firstname: "Sarah", lastname: "Miller", phone: "7605550142", user_type: "guardian")
    visitor.assign_license!(license_number: "D1234567", state: "CA")
    visitor.save!

    post dev_login_path(role: "user")

    post kiosk_check_ins_path, params: {
      scan: { firstname: "Sarah", lastname: "Miller", license_number: "D1234567", license_state: "CA", location: "secondary" }
    }
    visit = Visit.last
    assert_redirected_to kiosk_visit_path(visit)
    assert visit.checked_in?
    assert_equal "secondary", visit.location

    # Signing in again while already on campus does not create a duplicate visit
    assert_no_difference "Visit.count" do
      post kiosk_check_ins_path, params: {
        scan: { firstname: "Sarah", lastname: "Miller", license_number: "D1234567", license_state: "CA", location: "secondary" }
      }
      assert_redirected_to kiosk_visit_path(visit, already_signed_in: 1)
      follow_redirect!
      assert_includes response.body, "You're Already Signed In!"
    end

    get visit_badge_path(visit)
    assert_response :success
    assert_includes response.body, "Sarah Miller"
    assert_not_nil visit.reload.badge_printed_at

    post kiosk_check_outs_path, params: { visit_id: visit.id }
    assert_redirected_to kiosk_root_path
    assert visit.reload.checked_out?
    assert_equal "self", visit.checkout_method

    # Scanning an ID that is not currently signed in shows a clear flash alert
    post kiosk_check_outs_path, params: {
      scan: { firstname: "Sarah", lastname: "Miller", license_number: "D1234567", license_state: "CA" }
    }
    assert_redirected_to new_kiosk_check_out_path
    assert_equal "Sarah Miller is not currently signed in.", flash[:alert]
    follow_redirect!
    assert_includes response.body, "Sarah Miller is not currently signed in."
  end

  test "kiosk home offers separate guardian and vendor sign in" do
    post dev_login_path(role: "user")

    get kiosk_root_path
    assert_response :success
    assert_select "a[href=?]", new_kiosk_check_in_path(visitor_type: "guardian"), text: /Parent or Guardian/
    assert_select "a[href=?]", new_kiosk_check_in_path(visitor_type: "vendor"), text: /Vendor or Contractor/
    assert_select "a[href=?]", new_kiosk_check_out_path

    get new_kiosk_check_in_path(visitor_type: "vendor")
    assert_response :success
    assert_includes response.body, "Vendor / Contractor Sign In"
    assert_select "main.kiosk-accent-vendor"
    assert_select "input[type=hidden][name='scan[visitor_type]'][value=vendor]"

    get new_kiosk_check_in_path(visitor_type: "employee")
    assert_includes response.body, "Visitor Sign In"
    assert_select "input[name='scan[visitor_type]']", count: 0
  end

  test "vendor sign in preselects vendor type on first-time registration" do
    post dev_login_path(role: "user")

    post kiosk_check_ins_path, params: {
      scan: { firstname: "Dana", lastname: "Cruz", license_number: "V55555", license_state: "CA", visitor_type: "vendor" }
    }
    assert_redirected_to new_kiosk_registration_path
    follow_redirect!
    assert_select "main.kiosk-accent-vendor"
    assert_select "select[name='user[user_type]'] option[selected][value=vendor]"
  end

  test "first-time visitor registration flow" do
    post dev_login_path(role: "user")

    post kiosk_check_ins_path, params: {
      scan: { firstname: "New", lastname: "Vendor", license_number: "V99999", license_state: "CA", location: "gate" }
    }
    assert_redirected_to new_kiosk_registration_path
    follow_redirect!
    assert_response :success
    assert_includes response.body, "First-Time Visitor Registration"

    post kiosk_registrations_path, params: {
      license_number: "V99999",
      location: "gate",
      user: {
        firstname: "New",
        lastname: "Vendor",
        phone: "7605550188",
        email: "new.vendor@example.com",
        company: "Acme Electric",
        user_type: "vendor",
        license_state: "CA"
      }
    }

    visit = Visit.last
    assert_redirected_to kiosk_visit_path(visit)
    assert visit.checked_in?
    assert_equal "gate", visit.location
    assert_equal "Acme Electric", visit.visitor.company
  end

  test "blacklisted visitor triggers red alert and admin can override, force sign-out, and send SMS" do
    BlacklistEntry.create!(firstname: "Marcus", lastname: "Vance", notes: "Do not admit")
    visitor = User.create!(firstname: "Marcus", lastname: "Vance", phone: "7605550199")

    # Kiosk scans blacklisted visitor
    post dev_login_path(role: "user")
    post kiosk_check_ins_path, params: {
      scan: { firstname: "Marcus", lastname: "Vance" }
    }
    # Since no license/DOB match yet, register them
    post kiosk_registrations_path, params: {
      user: { firstname: "Marcus", lastname: "Vance", phone: "7605550199", user_type: "guardian" }
    }

    visit = Visit.last
    assert visit.pending_review?

    get kiosk_visit_path(visit)
    assert_response :success
    assert_includes response.body, "PLEASE WAIT FOR AN ADMINISTRATOR"

    # Admin logs in, overrides alert, sends SMS, then forces sign-out
    post dev_login_path(role: "admin")
    get admin_root_path
    assert_response :success
    assert_includes response.body, "Marcus Vance"

    post admin_visit_override_path(visit)
    assert visit.reload.checked_in?
    assert visit.overridden?

    post admin_sms_broadcasts_path, params: { message: "Campus drill in progress." }
    broadcast = SmsBroadcast.last
    assert_equal 1, broadcast.recipient_count
    assert_equal "sent", broadcast.status

    post admin_visit_checkout_path(visit)
    assert visit.reload.checked_out?
    assert_equal "admin", visit.checkout_method
  end

  test "admin can delete a visitor/user and cascade to referenced records" do
    post dev_login_path(role: "admin")
    admin = User.find_by!(email: "admin@tccs.org")

    target = User.create!(firstname: "Delete", lastname: "Me", role: "user", user_type: "employee")
    visit = Visit.create!(visitor: target, status: "checked_in", checked_in_at: Time.zone.now)
    other_visitor = User.create!(firstname: "Other", lastname: "Guest")
    other_visit = Visit.create!(visitor: other_visitor, status: "checked_out", checked_out_by: target, overridden_by: target)
    blacklist = BlacklistEntry.create!(firstname: "Bad", lastname: "Actor", created_by: target)
    broadcast = SmsBroadcast.create!(sender: target, message: "Test", recipient_count: 0, status: "sent", sent_at: Time.zone.now)

    delete admin_visitor_path(target)
    assert_redirected_to admin_visitors_path

    assert_nil User.find_by(id: target.id)
    assert_nil Visit.find_by(id: visit.id)
    assert_nil SmsBroadcast.find_by(id: broadcast.id)
    assert_nil other_visit.reload.checked_out_by_id
    assert_nil other_visit.overridden_by_id
    assert_nil blacklist.reload.created_by_id

    # Admin cannot delete their own account
    delete admin_visitor_path(admin)
    assert_redirected_to admin_visitor_path(admin)
    assert User.exists?(admin.id)
  end

  test "admin dashboard search and filters work without ambiguous column errors" do
    post dev_login_path(role: "admin")
    visitor = User.create!(firstname: "Clara", lastname: "Oswald", user_type: "guardian")
    Visit.create!(visitor: visitor, status: "checked_in", location: "elementary", checked_in_at: Time.zone.now)

    get admin_root_path, params: { filter: "on_campus", q: "Clara", user_type: "guardian", location: "elementary" }
    assert_response :success
    assert_includes response.body, "Clara Oswald"
  end

  test "admin can pre-add a new admin user and unapproved SSO users see contact IT page" do
    post dev_login_path(role: "admin")

    get new_admin_visitor_path
    assert_response :success

    post admin_visitors_path, params: {
      user: {
        firstname: "Jane",
        lastname: "Principal",
        email: "jane.principal@tccs.org",
        role: "admin",
        user_type: "employee"
      }
    }
    assert_redirected_to admin_visitors_path
    created = User.find_by!(email: "jane.principal@tccs.org")
    assert created.admin?

    # Unapproved Google SSO user (role: visitor) lands on /access_pending
    OmniAuth.config.test_mode = true
    OmniAuth.config.mock_auth[:google_oauth2] = OmniAuth::AuthHash.new(
      provider: "google_oauth2",
      uid: "pending-sso-999",
      info: { email: "newteacher@tccs.org", first_name: "New", last_name: "Teacher" }
    )

    delete session_path
    get "/api/auth/callback/google"
    assert_redirected_to access_pending_path
    follow_redirect!
    assert_response :success
    assert_includes response.body, "Admin Access Required"
    assert_includes response.body, "IT"

    get admin_root_path
    assert_redirected_to access_pending_path
  ensure
    OmniAuth.config.test_mode = false
  end
end
