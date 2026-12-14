require "test_helper"

class LegalPagesTest < ActionDispatch::IntegrationTest
  test "home page displays footer links to Privacy Policy and Terms & Conditions without linking to sms-opt-in" do
    get root_path
    assert_response :success

    assert_select "footer a[href=?]", privacy_path, text: "Privacy Policy"
    assert_select "footer a[href=?]", terms_path, text: "Terms & Conditions"
    assert_select "a[href=?]", sms_opt_in_path, count: 0
  end

  test "sms opt-in flow page is public and displays all three screenshots" do
    get sms_opt_in_path
    assert_response :success

    assert_select "h1", text: /Sign-In & SMS Opt-In Flow/
    assert_includes response.body, "Tri-City Christian School"
    assert_includes response.body, "signin-flow-1"
    assert_includes response.body, "signin-flow-2"
    assert_includes response.body, "signin-flow-3"
    assert_select "a[href=?]", privacy_path
    assert_select "a[href=?]", terms_path
  end

  test "privacy policy page is public and meets SMS compliance requirements" do
    get privacy_path
    assert_response :success

    assert_select "h1", text: "Privacy Policy"
    assert_includes response.body, "Tri-City Christian School"
    assert_includes response.body, "We do not sell or share your SMS opt-in data or personal information with third parties for marketing purposes"
    assert_includes response.body, "Information We Collect"
    assert_includes response.body, "How We Use Your Information"
  end

  test "terms and conditions page is public and meets SMS compliance requirements" do
    get terms_path
    assert_response :success

    assert_select "h1", text: "Terms & Conditions"
    assert_includes response.body, "Tri-City Christian School"
    assert_includes response.body, "SMS Terms"
    assert_match(/message and data rates may apply/i, response.body)
  end
end
