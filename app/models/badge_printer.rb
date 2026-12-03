require "json"
require "net/http"
require "uri"

class BadgePrinter
  def self.print(visit, badge_url: nil)
    new.print(visit, badge_url:)
  end

  def print(visit, badge_url: nil)
    visit.mark_badge_printed!

    if adapter_name == "printnode" && badge_url.present?
      send_to_printnode(visit, badge_url)
    else
      { mode: :browser, printed: true }
    end
  end

  private

  def adapter_name
    return ENV["BADGE_PRINTER_ADAPTER"] if ENV["BADGE_PRINTER_ADAPTER"].present?
    return "printnode" if ENV["PRINTNODE_API_KEY"].present? && ENV["PRINTNODE_PRINTER_ID"].present?

    "browser"
  end

  def send_to_printnode(visit, badge_url)
    uri = URI("https://api.printnode.com/printjobs")
    req = Net::HTTP::Post.new(uri.request_uri)
    req.basic_auth(ENV["PRINTNODE_API_KEY"], "")
    req["Content-Type"] = "application/json"
    req.body = JSON.generate(
      printerId: ENV["PRINTNODE_PRINTER_ID"].to_i,
      title: "Atrium Visitor Badge - #{visit.visitor.full_name}",
      contentType: "pdf_uri",
      content: badge_url,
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
