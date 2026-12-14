require "test_helper"
require "base64"

class SmsGatewayTest < ActiveSupport::TestCase
  ENV_KEYS = %w[
    SMS_ADAPTER
    TWILIO_ACCOUNT_SID
    TWILIO_API_KEY_SID
    TWILIO_API_KEY_SECRET
    TWILIO_AUTH_TOKEN
    TWILIO_FROM_NUMBER
  ].freeze

  setup do
    @original_env = ENV_KEYS.index_with { |k| ENV[k] }
    ENV_KEYS.each { |k| ENV.delete(k) }
  end

  teardown do
    @original_env.each { |k, v| ENV[k] = v }
  end

  test "authenticates with API key SID and secret while using Account SID in URL" do
    ENV["TWILIO_ACCOUNT_SID"] = "AC1234567890"
    ENV["TWILIO_API_KEY_SID"] = "SK9876543210"
    ENV["TWILIO_API_KEY_SECRET"] = "secret-value"
    ENV["TWILIO_FROM_NUMBER"] = "+17605550100"

    captured_uri = nil
    captured_req = nil
    fake_http = Object.new
    fake_http.define_singleton_method(:use_ssl=) { |_| }
    fake_http.define_singleton_method(:open_timeout=) { |_| }
    fake_http.define_singleton_method(:read_timeout=) { |_| }
    fake_http.define_singleton_method(:request) do |req|
      captured_req = req
      res = Net::HTTPCreated.new("1.1", "201", "Created")
      res.instance_variable_set(:@body, '{"sid":"SM123"}')
      res.instance_variable_set(:@read, true)
      res
    end

    original_new = Net::HTTP.method(:new)
    Net::HTTP.define_singleton_method(:new) do |host, port|
      captured_uri = "https://#{host}:#{port}"
      fake_http
    end

    begin
      assert SmsGateway.new.deliver_one(to: "+17605550199", body: "Security alert")
    ensure
      Net::HTTP.define_singleton_method(:new, &original_new)
    end

    assert_equal "https://api.twilio.com:443", captured_uri
    assert_equal "/2010-04-01/Accounts/AC1234567890/Messages.json", captured_req.path
    expected_auth = "Basic #{Base64.strict_encode64('SK9876543210:secret-value')}"
    assert_equal expected_auth, captured_req["Authorization"]
    assert_includes captured_req.body, "From=%2B17605550100"
    assert_includes captured_req.body, "To=%2B17605550199"
    assert_includes captured_req.body, "Body=Security+alert"
  end

  test "falls back to Account SID and Auth Token when API key is not set" do
    ENV["TWILIO_ACCOUNT_SID"] = "AC1234567890"
    ENV["TWILIO_AUTH_TOKEN"] = "legacy-token"
    ENV["TWILIO_FROM_NUMBER"] = "+17605550100"

    captured_req = nil
    fake_http = Object.new
    fake_http.define_singleton_method(:use_ssl=) { |_| }
    fake_http.define_singleton_method(:open_timeout=) { |_| }
    fake_http.define_singleton_method(:read_timeout=) { |_| }
    fake_http.define_singleton_method(:request) do |req|
      captured_req = req
      res = Net::HTTPCreated.new("1.1", "201", "Created")
      res.instance_variable_set(:@body, '{"sid":"SM456"}')
      res.instance_variable_set(:@read, true)
      res
    end

    original_new = Net::HTTP.method(:new)
    Net::HTTP.define_singleton_method(:new) { |_host, _port| fake_http }

    begin
      assert SmsGateway.new.deliver_one(to: "+17605550199", body: "Hello")
    ensure
      Net::HTTP.define_singleton_method(:new, &original_new)
    end

    expected_auth = "Basic #{Base64.strict_encode64('AC1234567890:legacy-token')}"
    assert_equal expected_auth, captured_req["Authorization"]
  end
end
