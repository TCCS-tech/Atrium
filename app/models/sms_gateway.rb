require "net/http"
require "uri"

class SmsGateway
  def self.deliver_bulk(recipients:, message:)
    new.deliver_bulk(recipients:, message:)
  end

  def deliver_bulk(recipients:, message:)
    return { sent_count: 0, failed_count: 0, status: "sent" } if recipients.empty?

    sent = 0
    failed = 0

    recipients.each do |recipient|
      next if recipient.phone.blank?

      if deliver_one(to: recipient.phone, body: message)
        sent += 1
      else
        failed += 1
      end
    end

    status = if failed == 0
      "sent"
    elsif sent > 0
      "partial"
    else
      "failed"
    end

    { sent_count: sent, failed_count: failed, status: status, adapter: adapter_name }
  end

  def deliver_one(to:, body:)
    case adapter_name
    when "twilio"
      deliver_via_twilio(to:, body:)
    else
      Rails.logger.info("[SmsGateway:mock] To: #{to} | Message: #{body}")
      true
    end
  end

  private

  def adapter_name
    return ENV["SMS_ADAPTER"] if ENV["SMS_ADAPTER"].present?
    return "twilio" if twilio_configured?

    "mock"
  end

  def twilio_configured?
    ENV["TWILIO_ACCOUNT_SID"].present? && twilio_credentials.present?
  end

  def twilio_credentials
    api_key_sid = ENV["TWILIO_API_KEY_SID"].to_s.strip
    api_key_secret = ENV["TWILIO_API_KEY_SECRET"].to_s.strip
    return [ api_key_sid, api_key_secret ] if api_key_sid.present? && api_key_secret.present?

    account_sid = ENV["TWILIO_ACCOUNT_SID"].to_s.strip
    auth_token = ENV["TWILIO_AUTH_TOKEN"].to_s.strip
    return [ account_sid, auth_token ] if account_sid.present? && auth_token.present?

    nil
  end

  def deliver_via_twilio(to:, body:)
    account_sid = ENV["TWILIO_ACCOUNT_SID"].to_s.strip
    auth_user, auth_pass = twilio_credentials
    from = ENV["TWILIO_FROM_NUMBER"].to_s.strip
    return false if account_sid.blank? || auth_user.blank? || auth_pass.blank? || from.blank?

    uri = URI("https://api.twilio.com/2010-04-01/Accounts/#{account_sid}/Messages.json")
    req = Net::HTTP::Post.new(uri.request_uri)
    req.basic_auth(auth_user, auth_pass)
    req.set_form_data("From" => from, "To" => to, "Body" => body)

    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 5
    http.read_timeout = 10

    res = http.request(req)
    unless res.is_a?(Net::HTTPSuccess)
      Rails.logger.error("[SmsGateway:twilio] Failed sending to #{to} (#{res.code}): #{res.body.to_s.truncate(300)}")
      return false
    end

    true
  rescue StandardError => e
    Rails.logger.error("[SmsGateway:twilio] Error sending to #{to}: #{e.message}")
    false
  end
end
