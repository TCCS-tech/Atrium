require "json"
require "net/http"
require "uri"

# Coordinates visitor badge printing across adapters:
#   - "agent"     (default when BADGE_PRINTER_ADAPTER=agent): queues a PrintJob for the local Go print agent
#   - "browser"   (default fallback): opens the printable HTML badge view for browser / AirPrint
#   - "printnode" (optional legacy): sends pdf_base64 to PrintNode API
class BadgePrinter
  def self.adapter_name
    new.adapter_name
  end

  def self.mode_for(location)
    return adapter_name if location.blank?

    AppSetting.print_mode_for(location)
  end

  def self.agent_mode?(location = nil)
    mode_for(location) == "agent"
  end

  def self.disabled_mode?(location = nil)
    mode_for(location) == "disabled"
  end

  def self.auto_print(visit, location: nil)
    target_location = location.presence || visit.location
    return nil unless target_location.present? && agent_mode?(target_location)

    PrintJob.enqueue_for_visit!(visit, location: target_location)
  rescue StandardError => e
    Rails.logger.error("[BadgePrinter] Auto-print enqueue failed for visit #{visit.id}: #{e.message}")
    nil
  end

  def self.print(visit, location: nil, badge_url: nil)
    new.print(visit, location: location, badge_url: badge_url)
  end

  def adapter_name
    return ENV["BADGE_PRINTER_ADAPTER"] if ENV["BADGE_PRINTER_ADAPTER"].present?
    return "printnode" if ENV["PRINTNODE_API_KEY"].present? && ENV["PRINTNODE_PRINTER_ID"].present?

    "agent"
  end

  def print(visit, location: nil, badge_url: nil)
    target_location = location.presence || visit.location

    case self.class.mode_for(target_location)
    when "agent"
      job = PrintJob.enqueue_for_visit!(visit, location: target_location)
      if job
        { mode: :agent, printed: true, print_job_id: job.id, location: job.location }
      else
        { mode: :agent, printed: false, error: "Visit has no print location assigned." }
      end
    when "printnode"
      visit.mark_badge_printed!
      send_to_printnode(visit)
    else
      visit.mark_badge_printed!
      { mode: :browser, printed: true }
    end
  end

  private

  def send_to_printnode(visit)
    pdf_bytes = BadgePdfGenerator.render(visit)
    uri = URI("https://api.printnode.com/printjobs")
    req = Net::HTTP::Post.new(uri.request_uri)
    req.basic_auth(ENV["PRINTNODE_API_KEY"], "")
    req["Content-Type"] = "application/json"
    req.body = JSON.generate(
      printerId: ENV["PRINTNODE_PRINTER_ID"].to_i,
      title: "Atrium Visitor Badge - #{visit.visitor.full_name}",
      contentType: "pdf_base64",
      content: Base64.strict_encode64(pdf_bytes),
      source: "Atrium"
    )

    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 5
    http.read_timeout = 10

    res = http.request(req)
    { mode: :printnode, printed: res.is_a?(Net::HTTPSuccess), status_code: res.code.to_i }
  rescue StandardError => e
    Rails.logger.error("[BadgePrinter:printnode] Error: #{e.message}")
    { mode: :browser, printed: false, error: e.message }
  end
end
