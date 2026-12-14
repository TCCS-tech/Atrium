require "test_helper"

class BlackbaudImportTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @original_env = {
      "BLACKBAUD_CLIENT_ID" => ENV["BLACKBAUD_CLIENT_ID"],
      "BLACKBAUD_CLIENT_SECRET" => ENV["BLACKBAUD_CLIENT_SECRET"],
      "BLACKBAUD_SUBSCRIPTION_KEY" => ENV["BLACKBAUD_SUBSCRIPTION_KEY"],
      "BLACKBAUD_REDIRECT_URI" => ENV["BLACKBAUD_REDIRECT_URI"]
    }
    ENV["BLACKBAUD_CLIENT_ID"] = "test-client-id"
    ENV["BLACKBAUD_CLIENT_SECRET"] = "test-client-secret"
    ENV["BLACKBAUD_SUBSCRIPTION_KEY"] = "test-sub-key"
    ENV["BLACKBAUD_REDIRECT_URI"] = nil
  end

  teardown do
    @original_env.each { |k, v| ENV[k] = v }
    AppSetting.clear_blackbaud_tokens!
    AppSetting.where(key: AppSetting::BLACKBAUD_IMPORT_STATUS_KEY).delete_all
  end

  test "kiosk user cannot access Blackbaud import page or callback" do
    post dev_login_path(role: "user")

    get admin_tools_blackbaud_import_path
    assert_redirected_to kiosk_root_path

    get blackbaud_oauth_callback_path(code: "abc", state: "xyz")
    assert_redirected_to kiosk_root_path
  end

  test "admin tools links to Blackbaud Import page and renders status JSON" do
    post dev_login_path(role: "admin")

    get admin_tools_path
    assert_response :success
    assert_includes response.body, "Blackbaud SKY API Import"
    assert_includes response.body, admin_tools_blackbaud_import_path

    get admin_tools_blackbaud_import_path
    assert_response :success
    assert_includes response.body, "SKY API OAuth 2.0 Connection"
    assert_includes response.body, "Import Students Now"
    assert_includes response.body, "/school/v1/lists/advanced/85356"

    get admin_tools_blackbaud_import_path(format: :json)
    assert_response :success
    json = JSON.parse(response.body)
    assert_equal "idle", json["status"]
    assert_equal false, json["running"]
    assert_equal 0, json["relations_count"]
    assert_equal 0, json["links_count"]
  end

  test "OAuth authorization redirects to Blackbaud and callback validates state and stores tokens" do
    post dev_login_path(role: "admin")

    post admin_tools_blackbaud_import_authorization_path
    assert_response :redirect
    location = URI(response.redirect_url)
    assert_equal "app.blackbaud.com", location.host
    assert_equal "/oauth/authorize", location.path

    query = URI.decode_www_form(location.query).to_h
    assert_equal "test-client-id", query["client_id"]
    assert_equal "code", query["response_type"]
    assert_equal "http://www.example.com/api/auth/callback/blackbaud", query["redirect_uri"]
    assert query["state"].present?

    # Wrong state is rejected
    get blackbaud_oauth_callback_path(code: "fake-code", state: "wrong-state")
    assert_redirected_to admin_tools_blackbaud_import_path
    assert_not AppSetting.blackbaud_connected?

    # Dev /callback route also routes to the Blackbaud OAuth callback
    get "/callback", params: { code: "fake-code", state: "wrong-state" }
    assert_redirected_to admin_tools_blackbaud_import_path
    assert_not AppSetting.blackbaud_connected?

    # Start fresh auth to get a valid session state
    post admin_tools_blackbaud_import_authorization_path
    valid_state = URI.decode_www_form(URI(response.redirect_url).query).to_h.fetch("state")

    fake_token_response = {
      "access_token" => "bb-access-token",
      "refresh_token" => "bb-refresh-token",
      "expires_in" => 3600,
      "environment_id" => "p-test-env",
      "environment_name" => "TCCS Sandbox",
      "email" => "admin@tccs.org"
    }

    fake_client = Object.new
    fake_client.define_singleton_method(:exchange_code!) do |code:, redirect_uri:|
      AppSetting.save_blackbaud_tokens!(fake_token_response, authorization_code: code)
      fake_token_response
    end

    original_new = Blackbaud::Client.method(:new)
    Blackbaud::Client.define_singleton_method(:new) { |*_, **_| fake_client }
    begin
      get blackbaud_oauth_callback_path(code: "real-auth-code", state: valid_state)
    ensure
      Blackbaud::Client.define_singleton_method(:new, &original_new)
    end

    assert_redirected_to admin_tools_blackbaud_import_path
    assert AppSetting.blackbaud_connected?
    assert_equal "real-auth-code", AppSetting.blackbaud_authorization_code
    assert_equal "bb-refresh-token", AppSetting.blackbaud_refresh_token

    delete admin_tools_blackbaud_import_authorization_path
    assert_redirected_to admin_tools_blackbaud_import_path
    assert_not AppSetting.blackbaud_connected?
  end

  test "admin can enqueue student import when connected and gets error when disconnected" do
    post dev_login_path(role: "admin")

    post admin_tools_blackbaud_import_path(format: :json)
    assert_response :unprocessable_entity

    AppSetting.save_blackbaud_tokens!(
      { "access_token" => "tok", "refresh_token" => "ref", "expires_in" => 3600 },
      authorization_code: "code-1"
    )

    assert_enqueued_with(job: ImportBlackbaudStudentsJob) do
      post admin_tools_blackbaud_import_path(format: :json)
    end

    assert_response :accepted
    json = JSON.parse(response.body)
    assert_equal true, json["running"]
    assert_equal "running", json["status"]
    assert json["logs"].any? { |l| l.include?("Queued Blackbaud student import") }

    # Duplicate click while running returns 409 conflict
    post admin_tools_blackbaud_import_path(format: :json)
    assert_response :conflict
  end
end
