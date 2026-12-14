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
    assert_nil flash[:notice]
    assert visit.reload.checked_out?
    assert_equal "self", visit.checkout_method
    follow_redirect!
    assert_select ".atrium-flash-stack", count: 0
    assert_select "[data-controller='signout-modal']" do
      assert_select ".kiosk-signout-modal-title", text: /Sarah Miller is signed out\./
      assert_select ".kiosk-signout-modal-close"
    end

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

  test "vendor sign in displays the selected type without a selector" do
    post dev_login_path(role: "user")

    post kiosk_check_ins_path, params: {
      scan: { firstname: "Dana", lastname: "Cruz", date_of_birth: "1985-06-15", license_number: "V55555", license_state: "CA", visitor_type: "vendor" }
    }
    assert_redirected_to new_kiosk_registration_path
    follow_redirect!
    assert_select "main.kiosk-accent-vendor"
    assert_select ".kiosk-profile-summary dd", text: "Vendor / Contractor"
    assert_select "[name='user[user_type]']", count: 0
  end

  test "first-time visitor registration flow" do
    post dev_login_path(role: "user")

    post kiosk_check_ins_path, params: {
      scan: { firstname: "New", lastname: "Vendor", date_of_birth: "1985-06-15", visitor_type: "vendor",
              license_number: "V99999", license_state: "CA", location: "gate" }
    }
    assert_redirected_to new_kiosk_registration_path
    follow_redirect!
    assert_response :success
    assert_includes response.body, "First-Time Visitor Registration"

    post kiosk_registrations_path, params: { user: { phone: "", company: "Acme Electric" } }
    assert_response :unprocessable_entity
    assert_includes response.body, "Phone can&#39;t be blank"
    assert_select ".kiosk-profile-summary dd", text: "New"
    assert_select "input[name='user[company]'][value='Acme Electric']"
    assert_select "[data-photo-capture-target=flipPrompt]", count: 0

    post kiosk_registrations_path, params: {
      license_number: "CHANGED",
      user: { phone: "7605550188", company: "Acme Electric", email: "ignore@example.com",
              firstname: "Other", lastname: "Name", date_of_birth: "1990-01-01", user_type: "employee", license_state: "NY" }
    }

    visit = Visit.last
    assert_redirected_to kiosk_visit_path(visit)
    assert visit.checked_in?
    assert_equal "gate", visit.location
    visitor = visit.visitor
    assert_equal "Acme Electric", visitor.company
    assert_equal "New Vendor", visitor.full_name
    assert_equal Date.new(1985, 6, 15), visitor.date_of_birth
    assert_equal "vendor", visitor.user_type
    assert_equal "CA", visitor.license_state
    assert_equal User.digest_license(license_number: "V99999", state: "CA"), visitor.license_number_digest
    assert_nil visitor.email
  end

  test "blacklisted visitor triggers red alert and admin can override, force sign-out, and send SMS" do
    BlacklistEntry.create!(firstname: "Marcus", lastname: "Vance", notes: "Do not admit")

    # Kiosk scans blacklisted visitor
    post dev_login_path(role: "user")
    post kiosk_check_ins_path, params: {
      scan: { firstname: "Marcus", lastname: "Vance", date_of_birth: "1980-05-12" }
    }
    # Since no license/DOB match yet, register them
    post kiosk_registrations_path, params: {
      user: { phone: "7605550199" }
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

    post admin_visit_override_path(visit),
      headers: { "Accept" => "text/vnd.turbo-stream.html, text/html", "Referer" => admin_root_url(filter: "pending") }
    assert_response :see_other
    assert_redirected_to admin_root_url(filter: "pending")
    assert visit.reload.checked_in?
    assert visit.overridden?

    post admin_sms_broadcasts_path, params: { message: "Campus drill in progress." }
    broadcast = SmsBroadcast.last
    assert_equal 1, broadcast.recipient_count
    assert_equal "sent", broadcast.status

    post admin_visit_checkout_path(visit),
      headers: { "Accept" => "text/vnd.turbo-stream.html, text/html", "Referer" => admin_root_url(filter: "on_campus") }
    assert_response :see_other
    assert_redirected_to admin_root_url(filter: "on_campus")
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

  test "guardian sign-in displays Blackbaud students with relationship or red No child found pill on dashboard" do
    relation = BlackbaudRelation.create!(
      bb_id: 5891369,
      firstname: "John",
      lastname: "Lynch"
    )
    tressa = BlackbaudStudent.create!(
      bb_id: 5888393,
      firstname: "Tressa",
      lastname: "Lynch",
      grad_year: 2036
    )
    luke = BlackbaudStudent.create!(
      bb_id: 5888394,
      firstname: "Luke",
      lastname: "Lynch",
      grad_year: 2034
    )
    archived_kid = BlackbaudStudent.create!(
      bb_id: 5888395,
      firstname: "ArchivedKid",
      lastname: "Lynch",
      grad_year: 2025,
      archived: 1.day.ago
    )

    BlackbaudStudentRelation.create!(student_bb_id: tressa.bb_id, relation_bb_id: relation.bb_id, relationship: "Parent")
    BlackbaudStudentRelation.create!(student_bb_id: luke.bb_id, relation_bb_id: relation.bb_id, relationship: "Grandparent")
    BlackbaudStudentRelation.create!(student_bb_id: archived_kid.bb_id, relation_bb_id: relation.bb_id, relationship: "Parent")

    matched_parent = User.create!(firstname: "JOHN", lastname: "LYNCH", user_type: "guardian")
    unmatched_parent = User.create!(firstname: "Mystery", lastname: "Parent", user_type: "guardian")
    vendor = User.create!(firstname: "Bob", lastname: "Builder", user_type: "vendor", company: "BuildCo")

    matched_visit = Visit::CheckIn.perform!(matched_parent, location: "elementary")
    unmatched_visit = Visit::CheckIn.perform!(unmatched_parent, location: "elementary")
    vendor_visit = Visit::CheckIn.perform!(vendor, location: "gate")

    assert_equal [
      { "name" => "Luke Lynch", "relationship" => "Grandparent" },
      { "name" => "Tressa Lynch", "relationship" => "Parent" }
    ], matched_visit.blackbaud_students
    assert_equal [], unmatched_visit.blackbaud_students
    assert_nil vendor_visit.blackbaud_students

    post dev_login_path(role: "admin")
    get admin_root_path
    assert_response :success

    assert_select "#admin_row_visit_#{matched_visit.id}" do
      assert_select ".badge", text: "Luke Lynch (Grandparent)"
      assert_select ".badge", text: "Tressa Lynch (Parent)"
      assert_select ".badge", text: /ArchivedKid/, count: 0
      assert_select ".badge", text: "No child found", count: 0
    end

    assert_select "#admin_row_visit_#{unmatched_visit.id}" do
      assert_select ".badge.text-bg-danger", text: "No child found"
    end

    assert_select "#admin_row_visit_#{vendor_visit.id}" do
      assert_select ".badge", text: "No child found", count: 0
    end
  end

  test "visitor can schedule, change, and cancel timed auto sign-out on final check-in page" do
    visitor = User.create!(firstname: "Quick", lastname: "Dropoff", user_type: "guardian")
    visit = Visit::CheckIn.perform!(visitor, location: "elementary")

    post dev_login_path(role: "user")

    get kiosk_visit_path(visit)
    assert_response :success
    assert_includes response.body, "Quick visit? Auto sign-out after:"
    assert_includes response.body, "15 min"
    assert_includes response.body, "30 min"
    assert_includes response.body, "60 min"

    # Schedule 15 min auto sign-out
    assert_enqueued_with(job: ScheduledAutoCheckoutJob) do
      patch kiosk_visit_auto_checkout_path(visit, minutes: 15)
    end
    assert_redirected_to kiosk_visit_path(visit)
    first_target = visit.reload.auto_checkout_at
    assert_not_nil first_target

    # Change mind to 60 min: old 15-min job becomes a no-op
    patch kiosk_visit_auto_checkout_path(visit, minutes: 60)
    second_target = visit.reload.auto_checkout_at
    assert_operator second_target, :>, first_target

    ScheduledAutoCheckoutJob.perform_now(visit.id, first_target.to_i)
    assert visit.reload.checked_in?, "Stale 15-min job must not sign out after switching to 60 min"

    # Matching 60-min job signs visitor out cleanly
    ScheduledAutoCheckoutJob.perform_now(visit.id, second_target.to_i)
    assert visit.reload.checked_out?
    assert_equal "auto", visit.checkout_method

    # Cancelling auto sign-out clears timestamp and prevents scheduled job from signing out
    visit_2 = Visit::CheckIn.perform!(visitor, location: "gate")
    patch kiosk_visit_auto_checkout_path(visit_2, minutes: 30)
    cancelled_target = visit_2.reload.auto_checkout_at
    delete kiosk_visit_auto_checkout_path(visit_2)
    assert_nil visit_2.reload.auto_checkout_at

    ScheduledAutoCheckoutJob.perform_now(visit_2.id, cancelled_target.to_i)
    assert visit_2.reload.checked_in?, "Cancelled auto sign-out must not sign visitor out"
  end

  test "admin visitors directory filters by visited_on date" do
    target_date = Date.new(2026, 12, 1)
    other_date = Date.new(2026, 12, 2)

    visited_target = User.create!(firstname: "TargetDay", lastname: "Visitor", user_type: "guardian")
    visited_other = User.create!(firstname: "OtherDay", lastname: "Visitor", user_type: "guardian")
    never_visited = User.create!(firstname: "NeverVisited", lastname: "Person", user_type: "guardian")

    # Two visits on target_date should only list the visitor once
    visited_target.visits.create!(status: "checked_out", checked_in_at: target_date.in_time_zone.change(hour: 9))
    visited_target.visits.create!(status: "checked_out", checked_in_at: target_date.in_time_zone.change(hour: 14))
    visited_other.visits.create!(status: "checked_out", checked_in_at: other_date.in_time_zone.change(hour: 10))

    post dev_login_path(role: "admin")
    get admin_visitors_path(visited_on: target_date.iso8601)
    assert_response :success

    assert_select "tbody tr", count: 1
    assert_select "tbody tr a", text: "TargetDay Visitor", count: 1
    refute_includes response.body, "OtherDay Visitor"
    refute_includes response.body, never_visited.full_name
  end

  test "kiosk sign-out page lists visitors alphabetically by lastname, firstname without scanner" do
    zoe = User.create!(firstname: "Zoe", lastname: "Zimmerman", user_type: "guardian")
    adam = User.create!(firstname: "Adam", lastname: "Anderson", user_type: "guardian")
    ben = User.create!(firstname: "Ben", lastname: "anderson", user_type: "guardian")

    Visit::CheckIn.perform!(zoe, location: "elementary")
    Visit::CheckIn.perform!(ben, location: "elementary")
    Visit::CheckIn.perform!(adam, location: "elementary")

    post dev_login_path(role: "user")
    get new_kiosk_check_out_path
    assert_response :success

    assert_select "[data-controller='barcode-scanner']", count: 0
    names = css_select(".kiosk-checkout-name").map { |el| el.text.strip }
    assert_equal [ "Anderson, Adam", "anderson, Ben", "Zimmerman, Zoe" ], names
  end

  test "admin dashboard Today and All History tabs support date picker filter" do
    day_one = Date.new(2026, 12, 1)
    day_two = Date.new(2026, 12, 2)

    v1 = User.create!(firstname: "DayOne", lastname: "Guest", user_type: "guardian")
    v2 = User.create!(firstname: "DayTwo", lastname: "Guest", user_type: "guardian")

    v1.visits.create!(status: "checked_out", checked_in_at: day_one.in_time_zone.change(hour: 10))
    v2.visits.create!(status: "checked_out", checked_in_at: day_two.in_time_zone.change(hour: 10))

    post dev_login_path(role: "admin")

    # On Campus tab hides the date picker
    get admin_root_path(filter: "on_campus")
    assert_response :success
    assert_select "input[type=date][name=date]", count: 0

    # Today tab shows date picker and filters to selected date
    get admin_root_path(filter: "today", date: day_one.iso8601)
    assert_response :success
    assert_select "input[type=date][name=date][value=?]", day_one.iso8601
    assert_includes response.body, "DayOne Guest"
    refute_includes response.body, "DayTwo Guest"

    # All History tab shows date picker and filters to selected date
    get admin_root_path(filter: "all", date: day_two.iso8601)
    assert_response :success
    assert_select "input[type=date][name=date][value=?]", day_two.iso8601
    assert_includes response.body, "DayTwo Guest"
    refute_includes response.body, "DayOne Guest"
  end

  test "phone check-in page looks up returning visitors by phone and requires license registration when unmatched" do
    returning = User.create!(firstname: "Phone", lastname: "Visitor", phone: "(760) 555-0177", user_type: "guardian")
    post dev_login_path(role: "user")

    get new_kiosk_check_in_path(visitor_type: "guardian")
    assert_response :success
    assert_select "a[href=?]", new_kiosk_phone_check_in_path(visitor_type: "guardian")
    assert_select "#manualEntryModal", count: 0

    get new_kiosk_phone_check_in_path(visitor_type: "guardian")
    assert_response :success
    assert_select "input[name='phone_check_in[phone]']", count: 1

    # Unknown phone number does NOT bypass to registration; renders inline error (no toast)
    assert_no_difference "Visit.count" do
      post kiosk_phone_check_ins_path, params: { phone_check_in: { phone: "760-555-9999", location: "elementary", visitor_type: "guardian" } }
    end
    assert_response :unprocessable_entity
    assert_select ".atrium-flash-stack", count: 0
    assert_select ".alert-danger", text: /driver's license/
    assert_select "input[name='phone_check_in[phone]'][value='760-555-9999']"

    # Matching phone number signs returning visitor in
    assert_difference "Visit.count", 1 do
      post kiosk_phone_check_ins_path, params: { phone_check_in: { phone: "760-555-0177", location: "secondary", visitor_type: "guardian" } }
    end
    visit = Visit.last
    assert_redirected_to kiosk_visit_path(visit)
    assert_equal returning.id, visit.visitor_id
    assert_equal "secondary", visit.location
  end

  test "admin can manually add a visitor with all profile fields" do
    post dev_login_path(role: "admin")

    get admin_visitors_path
    assert_response :success
    assert_select "a[href=?]", new_admin_visitor_path(kind: "visitor"), text: "Add Visitor"
    assert_select "a[href=?]", new_admin_visitor_path, text: "Add Admin"

    get new_admin_visitor_path(kind: "visitor")
    assert_response :success
    assert_includes response.body, "Add Visitor"

    assert_difference "User.count", 1 do
      post admin_visitors_path, params: {
        kind: "visitor",
        license_number: "D8887777",
        user: {
          firstname: "Manual",
          lastname: "Guest",
          user_type: "vendor",
          date_of_birth: "1984-07-04",
          phone: "(760) 555-0192",
          email: "manual.guest@example.com",
          company: "Pacific HVAC",
          license_state: "CA"
        }
      }
    end

    created = User.find_by!(email: "manual.guest@example.com")
    assert_redirected_to admin_visitor_path(created)
    assert created.visitor?
    assert created.vendor?
    assert_equal "+17605550192", created.phone
    assert_equal Date.new(1984, 7, 4), created.date_of_birth
    assert_equal "Pacific HVAC", created.company
    assert_equal "CA", created.license_state
    assert_not_nil created.license_number_digest
  end

  test "Alerts tab displays all alerts including overridden and denied with actor name and paginates at 100" do
    post dev_login_path(role: "admin")
    admin = User.find_by!(email: "admin@tccs.org")

    normal_visitor = User.create!(firstname: "Clean", lastname: "Visitor")
    normal_visit = Visit.create!(visitor: normal_visitor, status: "checked_in", checked_in_at: 2.hours.ago)

    pending_visitor = User.create!(firstname: "Pending", lastname: "Alert")
    pending_visit = Visit.create!(visitor: pending_visitor, status: "pending_review", alert_reason: "blacklist", created_at: 3.hours.ago)

    overridden_visitor = User.create!(firstname: "Allowed", lastname: "Override")
    overridden_visit = Visit.create!(
      visitor: overridden_visitor,
      status: "checked_out",
      alert_reason: "sex_offender",
      checked_in_at: 2.days.ago,
      checked_out_at: 2.days.ago + 1.hour,
      checkout_method: "admin",
      overridden_by: admin,
      overridden_at: 2.days.ago
    )

    denied_visitor = User.create!(firstname: "Blocked", lastname: "Entry")
    denied_visit = Visit.create!(
      visitor: denied_visitor,
      status: "denied",
      alert_reason: "both",
      overridden_by: admin,
      overridden_at: 1.day.ago,
      created_at: 1.day.ago
    )

    get admin_root_path(filter: "alerts")
    assert_response :success

    assert_select "#admin_row_visit_#{normal_visit.id}", count: 0

    assert_select "#admin_row_visit_#{pending_visit.id}" do
      assert_select ".badge", text: "Alert: Blocklist"
    end

    assert_select "#admin_row_visit_#{overridden_visit.id}" do
      assert_select ".badge", text: "Overridden"
      assert_select ".badge", text: "Sex offender"
      assert_select "div", text: "Overridden by #{admin.full_name}"
    end

    assert_select "#admin_row_visit_#{denied_visit.id}" do
      assert_select ".badge", text: "Denied"
      assert_select ".badge", text: "Blocklist & Sex offender"
      assert_select "div", text: "Denied by #{admin.full_name}"
    end

    # Verify pagination page size is 100
    bulk_visitor = User.create!(firstname: "Bulk", lastname: "Alert")
    now = Time.zone.now
    Visit.insert_all!(
      100.times.map do |i|
        {
          visitor_id: bulk_visitor.id,
          status: "denied",
          alert_reason: "blacklist",
          overridden_by_id: admin.id,
          overridden_at: now - (i + 5).days,
          created_at: now - (i + 5).days,
          updated_at: now - (i + 5).days
        }
      end
    )

    get admin_root_path(filter: "alerts")
    assert_response :success
    assert_select "#admin_visits_list tr", count: 100

    get admin_root_path(filter: "alerts", page: 2)
    assert_response :success
    assert_select "#admin_visits_list tr", count: 3
  end

  test "admin visitor profile lists all associated Blackbaud students with relationship, grad year, and status" do
    post dev_login_path(role: "admin")

    visitor = User.create!(firstname: "SALLY", lastname: "GOYA", user_type: "guardian")
    unmatched_guardian = User.create!(firstname: "Nobody", lastname: "Here", user_type: "guardian")
    vendor = User.create!(firstname: "Sally", lastname: "Goya", user_type: "vendor")
    employee = User.create!(firstname: "Sally", lastname: "Goya", user_type: "employee")

    relation = BlackbaudRelation.create!(bb_id: 5891369, firstname: "Sally", lastname: "Goya")
    active_student = BlackbaudStudent.create!(bb_id: 5888393, firstname: "Arya", lastname: "Aclan", grad_year: 2036)
    archived_student = BlackbaudStudent.create!(bb_id: 5888394, firstname: "Older", lastname: "Aclan", grad_year: 2025, archived: 1.week.ago)

    BlackbaudStudentRelation.create!(
      student_bb_id: active_student.bb_id,
      relation_bb_id: relation.bb_id,
      relationship: "Grandparent",
      no_contact: false
    )
    BlackbaudStudentRelation.create!(
      student_bb_id: archived_student.bb_id,
      relation_bb_id: relation.bb_id,
      relationship: "Grandparent",
      no_contact: true
    )

    get admin_visitor_path(visitor)
    assert_response :success
    assert_includes response.body, "Associated Students (2)"
    assert_includes response.body, "Arya Aclan"
    assert_includes response.body, "2036"
    assert_includes response.body, "Grandparent"
    assert_includes response.body, "Older Aclan"
    assert_includes response.body, "2025"
    assert_select ".badge.bg-success", text: "Active"
    assert_select ".badge.bg-secondary", text: "Archived"
    assert_select ".badge.bg-danger", text: "No Contact"

    get admin_visitor_path(unmatched_guardian)
    assert_response :success
    assert_includes response.body, "Associated Students (0)"
    assert_includes response.body, "No associated students found in Blackbaud for this visitor."

    get admin_visitor_path(vendor)
    assert_response :success
    assert_not_includes response.body, "Associated Students"

    get admin_visitor_path(employee)
    assert_response :success
    assert_not_includes response.body, "Associated Students"
  end
end
