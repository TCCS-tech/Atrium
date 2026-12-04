class SecurityAlertNotifier
  def self.notify(visit)
    new(visit).notify
  end

  def initialize(visit)
    @visit = visit
  end

  def notify
    url = alert_url
    location_label = @visit.location.present? ? @visit.location.titleize : "Front Desk"
    reason_label = @visit.alert_reason_label
    message = "TCCS SECURITY ALERT (#{location_label}): #{@visit.visitor.full_name} flagged (#{reason_label}). Review details: #{url}"

    unless AppSetting.security_alert_sms_enabled?
      record_sms_log(status: "skipped", adapter: SmsGateway.new.send(:adapter_name), recipients: [], message:, url:)
      return { status: "skipped", sent_count: 0 }
    end

    contacts = SecurityContact.active.to_a
    if contacts.empty?
      record_sms_log(status: "no_contacts", adapter: SmsGateway.new.send(:adapter_name), recipients: [], message:, url:)
      return { status: "no_contacts", sent_count: 0 }
    end

    result = SmsGateway.deliver_bulk(recipients: contacts, message: message)
    record_sms_log(
      status: result[:status],
      adapter: result[:adapter],
      recipients: contacts.map { |c| "#{c.name} (#{c.phone})" },
      message: message,
      url: url
    )
    result
  rescue StandardError => e
    Rails.logger.error("[SecurityAlertNotifier] Failed for visit #{@visit.id}: #{e.class} #{e.message}")
    { status: "failed", sent_count: 0, error: e.message }
  end

  private

  def record_sms_log(status:, adapter:, recipients:, message:, url:)
    details = (@visit.alert_details || {}).merge(
      "security_sms" => {
        "status" => status,
        "adapter" => adapter,
        "recipients" => recipients,
        "message" => message,
        "url" => url,
        "sent_at" => Time.zone.now.strftime("%b %-d, %Y %-I:%M %p %Z")
      }
    )
    @visit.update_column(:alert_details, details)
    @visit.broadcast_replace_to(
      "admin_visits",
      target: ActionView::RecordIdentifier.dom_id(@visit, :alert_card),
      partial: "admin/visits/alert_card",
      locals: { visit: @visit }
    )
  end

  def alert_url
    token = @visit.ensure_security_alert_token!
    host = ENV["APP_HOST"].presence || ENV["RENDER_EXTERNAL_HOSTNAME"].presence || "localhost:3000"
    protocol = Rails.env.production? || ENV["RENDER_EXTERNAL_HOSTNAME"].present? ? "https" : "http"

    Rails.application.routes.url_helpers.security_alert_url(token, host: host, protocol: protocol)
  end
end
