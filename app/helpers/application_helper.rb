module ApplicationHelper
  def format_sms_with_link(message, url = nil)
    text = message.to_s
    target_url = url.presence || text[%r{https?://\S+}]
    return text unless target_url.present? && target_url.match?(/\Ahttps?:\/\//i) && text.include?(target_url)

    before, after = text.split(target_url, 2)
    safe_join([
      before,
      link_to(target_url, target_url, target: "_blank", rel: "noopener noreferrer", class: "fw-semibold text-decoration-underline"),
      after
    ])
  end
end
