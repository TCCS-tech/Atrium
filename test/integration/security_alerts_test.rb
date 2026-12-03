require "test_helper"

class SecurityAlertsTest < ActionDispatch::IntegrationTest
  test "admin manages security contacts and toggle, and public alert link works without login" do
    post dev_login_path(role: "admin")

    post admin_security_contacts_path, params: {
      security_contact: { name: "Chief Ramirez", phone: "(760) 555-0177" }
    }
    assert_redirected_to admin_tools_path
    contact = SecurityContact.last
    assert_equal "+17605550177", contact.phone

    # Flagged visitor check-in triggers SecurityAlertNotifier
    visitor = User.create!(firstname: "Demo", lastname: "Offender", user_type: "vendor", company: "Test Co")
    visit = Visit::CheckIn.perform!(visitor, location: "gate")
    assert visit.pending_review?

    # Toggle notifications OFF -> SecurityAlertNotifier skips delivery
    patch admin_tools_settings_path, params: { security_alert_sms_enabled: "false" }
    assert_redirected_to admin_tools_path
    assert_not AppSetting.security_alert_sms_enabled?
    result = SecurityAlertNotifier.notify(visit)
    assert_equal "skipped", result[:status]

    # Toggle back ON -> delivers to active security contacts
    patch admin_tools_settings_path, params: { security_alert_sms_enabled: "true" }
    assert AppSetting.security_alert_sms_enabled?
    result = SecurityAlertNotifier.notify(visit)
    assert_equal "sent", result[:status]
    assert_equal 1, result[:sent_count]

    # Sign out so we verify the mobile alert page requires NO login
    delete session_path

    token = visit.ensure_security_alert_token!
    assert_equal 12, token.length
    get security_alert_path(token)
    assert_response :success
    assert_includes response.body, "Demo Offender"
    assert_includes response.body, "gate"
    assert_includes response.body, "SYNTHETIC DEMO OFFENSE"
    assert_not_includes response.body, "Dashboard"

    # Expired token (> 24 hours old) returns 404
    visit.update_column(:created_at, 25.hours.ago)
    get security_alert_path(token)
    assert_response :not_found

    # Invalid token returns 404
    get security_alert_path("invalid-token-123")
    assert_response :not_found
  end
end
