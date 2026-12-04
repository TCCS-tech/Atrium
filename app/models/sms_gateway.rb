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
    return "twilio" if ENV["TWILIO_ACCOUNT_SID"].present? && ENV["TWILIO_AUTH_TOKEN"].present?

    "mock"
  end

  def deliver_via_twilio(to:, body:)
    sid = ENV["TWILIO_ACCOUNT_SID"]
    token = ENV["TWILIO_AUTH_TOKEN"]
    from = ENV["TWILIO_FROM_NUMBER"]
    return false if sid.blank? || token.blank? || from.blank?

    uri = URI("https://api.twilio.com/2010-04-01/Accounts/#{sid}/Messages.json")
    req = Net::HTTP::Post.new(uri.request_uri)
    req.basic_auth(sid, token)
    req.set_form_data("From" => from, "To" => to, "Body" => body)

    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 5
    http.read_timeout = 10

    res = http.request(req)
    res.is_a?(Net::HTTPSuccess)
  rescue StandardError => e
    Rails.logger.error("[SmsGateway:twilio] Error sending to #{to}: #{e.message}")
    false
  end
end
