class SecurityAlertNotifier
  def self.notify(visit)
    new(visit).notify
  end

  def initialize(visit)
    @visit = visit
  end

  def notify
    return { status: "skipped", sent_count: 0 } unless AppSetting.security_alert_sms_enabled?

    contacts = SecurityContact.active.to_a
    return { status: "no_contacts", sent_count: 0 } if contacts.empty?

    url = alert_url
    location_label = @visit.location.present? ? @visit.location.titleize : "Front Desk"
    reason_label = @visit.alert_reason_label
    message = "TCCS SECURITY ALERT (#{location_label}): #{@visit.visitor.full_name} flagged (#{reason_label}). Review details: #{url}"

    SmsGateway.deliver_bulk(recipients: contacts, message: message)
  rescue StandardError => e
    Rails.logger.error("[SecurityAlertNotifier] Failed for visit #{@visit.id}: #{e.class} #{e.message}")
    { status: "failed", sent_count: 0, error: e.message }
  end

  private

  def alert_url
    token = @visit.ensure_security_alert_token!
    host = ENV["APP_HOST"].presence || ENV["RENDER_EXTERNAL_HOSTNAME"].presence || "localhost:3000"
    protocol = Rails.env.production? || ENV["RENDER_EXTERNAL_HOSTNAME"].present? ? "https" : "http"

    Rails.application.routes.url_helpers.security_alert_url(token, host: host, protocol: protocol)
  end
end
