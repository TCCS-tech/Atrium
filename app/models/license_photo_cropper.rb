require "base64"
require "json"
require "net/http"
require "tempfile"
require "uri"

class LicensePhotoCropper
  # Fallback portrait region for mock mode (card framed inside camera guide, 0..1000 scale)
  DEFAULT_PORTRAIT_BOX = { "ymin" => 220, "xmin" => 140, "ymax" => 760, "xmax" => 420 }.freeze
  GENERIC_AVATAR_PATH = Rails.root.join("app/assets/images/generic_headshot.png")

  def self.crop_and_attach(visitor)
    new(visitor).crop_and_attach
  end

  def self.crop_preview(file_path:, content_type: "image/jpeg")
    new(nil).crop_preview(file_path:, content_type:)
  end

  def self.current_adapter
    new(nil).send(:adapter_name)
  end

  def initialize(visitor, http_client: nil)
    @visitor = visitor
    @http_client = http_client
  end

  def crop_and_attach
    return false unless @visitor.license_front_image.attached?

    @visitor.license_front_image.open do |tempfile|
      with_normalized_orientation(tempfile.path) do |normalized_path|
        detection = detect_face_box(normalized_path, "image/jpeg")

        if detection[:fallback]
          Rails.logger.warn("[LicensePhotoCropper] Using generic headshot avatar for user #{@visitor.id}: #{detection[:error]}")
          return attach_generic_avatar
        end

        cropped_file = crop_image(normalized_path, detection[:box])

        if cropped_file
          @visitor.badge_photo.attach(
            io: File.open(cropped_file.path),
            filename: "badge_photo_#{@visitor.id}.jpg",
            content_type: "image/jpeg"
          )
          cropped_file.close! if cropped_file.respond_to?(:close!)
          true
        else
          attach_generic_avatar
        end
      end
    end
  rescue StandardError => e
    Rails.logger.error("[LicensePhotoCropper] Failed for user #{@visitor.id}: #{e.class} #{e.message}")
    attach_generic_avatar
  end

  def crop_preview(file_path:, content_type: "image/jpeg")
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    with_normalized_orientation(file_path) do |normalized_path|
      detection = detect_face_box(normalized_path, "image/jpeg")
      cropped_file = detection[:fallback] ? nil : crop_image(normalized_path, detection[:box])
      elapsed_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round

      original_b64 = Base64.strict_encode64(File.binread(normalized_path))
      cropped_data_url = if cropped_file
        data = Base64.strict_encode64(File.binread(cropped_file.path))
        cropped_file.close! if cropped_file.respond_to?(:close!)
        "data:image/jpeg;base64,#{data}"
      elsif GENERIC_AVATAR_PATH.exist?
        "data:image/png;base64,#{Base64.strict_encode64(File.binread(GENERIC_AVATAR_PATH))}"
      end

      {
        adapter: adapter_name,
        box: detection[:box],
        fallback: detection[:fallback],
        error: detection[:error],
        duration_ms: elapsed_ms,
        original_data_url: "data:image/jpeg;base64,#{original_b64}",
        cropped_data_url: cropped_data_url
      }
    end
  end

  private

  def adapter_name
    return ENV["PHOTO_CROPPER_ADAPTER"] if ENV["PHOTO_CROPPER_ADAPTER"].present?
    return "gemini" if ENV["GEMINI_API_KEY"].present?
    return "openai" if ENV["OPENAI_API_KEY"].present?

    "mock"
  end

  def prompt_text
    AppSetting.photo_cropper_prompt
  end

  # Apply EXIF orientation once up front so the LLM and Vips use the exact same pixel coordinates
  def with_normalized_orientation(file_path)
    tmp = nil
    begin
      image = Vips::Image.new_from_file(file_path).autorot
      tmp = Tempfile.new([ "atrium_norm", ".jpg" ])
      tmp.close
      image.jpegsave(tmp.path, Q: 92)
      path_to_use = tmp.path
    rescue StandardError => e
      Rails.logger.warn("[LicensePhotoCropper] autorot skipped: #{e.message}")
      path_to_use = file_path
    end

    yield path_to_use
  ensure
    tmp&.unlink
  end

  def detect_face_box(file_path, content_type)
    case adapter_name
    when "gemini"
      detect_with_gemini(file_path, content_type)
    when "openai"
      detect_with_openai(file_path, content_type)
    else
      { box: DEFAULT_PORTRAIT_BOX, fallback: false, error: nil }
    end
  end

  def detect_with_gemini(file_path, content_type)
    api_key = ENV["GEMINI_API_KEY"]
    if api_key.blank?
      return { box: DEFAULT_PORTRAIT_BOX, fallback: true, error: "Missing GEMINI_API_KEY" }
    end

    budget = GeminiBudget.reserve!(endpoint: "generate_content")
    if budget.depleted?
      Rails.logger.warn("[LicensePhotoCropper] Gemini safety limit reached (#{budget.window}: #{budget.count}/#{budget.limit})")
      return { box: DEFAULT_PORTRAIT_BOX, fallback: true, error: "Gemini API safety limit reached (#{budget.window}: #{budget.count}/#{budget.limit})" }
    end

    model = ENV.fetch("GEMINI_MODEL", "gemini-3.5-flash-lite")
    uri = URI("https://generativelanguage.googleapis.com/v1beta/models/#{model}:generateContent?key=#{api_key}")
    encoded = Base64.strict_encode64(File.binread(file_path))

    payload = {
      contents: [ {
        parts: [
          {
            text: prompt_text
          },
          {
            inline_data: { mime_type: content_type || "image/jpeg", data: encoded }
          }
        ]
      } ],
      generationConfig: { responseMimeType: "application/json", temperature: 0 }
    }

    response = post_json(uri, payload)
    if response["error"].present?
      msg = response.dig("error", "message") || response["error"].to_s
      return { box: DEFAULT_PORTRAIT_BOX, fallback: true, error: "Gemini API: #{msg}" }
    end

    text = response.dig("candidates", 0, "content", "parts", 0, "text")
    box = parse_box(text)

    if box
      { box: pad_box(box), fallback: false, error: nil }
    else
      { box: DEFAULT_PORTRAIT_BOX, fallback: true, error: "Unparseable Gemini response: #{text.to_s.truncate(120)}" }
    end
  rescue StandardError => e
    Rails.logger.warn("[LicensePhotoCropper] Gemini fallback: #{e.message}")
    { box: DEFAULT_PORTRAIT_BOX, fallback: true, error: e.message }
  end

  def detect_with_openai(file_path, content_type)
    api_key = ENV["OPENAI_API_KEY"]
    if api_key.blank?
      return { box: DEFAULT_PORTRAIT_BOX, fallback: true, error: "Missing OPENAI_API_KEY" }
    end

    uri = URI("https://api.openai.com/v1/chat/completions")
    encoded = Base64.strict_encode64(File.binread(file_path))
    mime = content_type || "image/jpeg"

    payload = {
      model: "gpt-4o-mini",
      temperature: 0,
      response_format: { type: "json_object" },
      messages: [ {
        role: "user",
        content: [
          {
            type: "text",
            text: prompt_text
          },
          {
            type: "image_url",
            image_url: { url: "data:#{mime};base64,#{encoded}" }
          }
        ]
      } ]
    }

    response = post_json(uri, payload, headers: { "Authorization" => "Bearer #{api_key}" })
    if response["error"].present?
      msg = response.dig("error", "message") || response["error"].to_s
      return { box: DEFAULT_PORTRAIT_BOX, fallback: true, error: "OpenAI API: #{msg}" }
    end

    text = response.dig("choices", 0, "message", "content")
    box = parse_box(text)

    if box
      { box: pad_box(box), fallback: false, error: nil }
    else
      { box: DEFAULT_PORTRAIT_BOX, fallback: true, error: "Unparseable OpenAI response: #{text.to_s.truncate(120)}" }
    end
  rescue StandardError => e
    Rails.logger.warn("[LicensePhotoCropper] OpenAI fallback: #{e.message}")
    { box: DEFAULT_PORTRAIT_BOX, fallback: true, error: e.message }
  end

  def post_json(uri, payload, headers: {})
    return @http_client.call(uri, payload, headers) if @http_client

    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 5
    http.read_timeout = 20

    req = Net::HTTP::Post.new(uri.request_uri)
    req["Content-Type"] = "application/json"
    headers.each { |k, v| req[k] = v }
    req.body = JSON.generate(payload)

    res = http.request(req)
    JSON.parse(res.body)
  end

  def parse_box(text)
    return nil if text.blank?

    parsed = JSON.parse(text)
    parsed = parsed.first if parsed.is_a?(Array)
    return nil unless parsed.is_a?(Hash)

    coords = if parsed["box_2d"].is_a?(Array) && parsed["box_2d"].length == 4
      parsed["box_2d"].map(&:to_i)
    else
      %w[ymin xmin ymax xmax].map { |k| parsed[k].to_i }
    end

    ymin, xmin, ymax, xmax = coords
    return nil unless ymax > ymin && xmax > xmin

    {
      "ymin" => ymin.clamp(0, 999),
      "xmin" => xmin.clamp(0, 999),
      "ymax" => ymax.clamp(1, 1000),
      "xmax" => xmax.clamp(1, 1000)
    }
  end

  # Add a small symmetric margin (5%) so the head/ears are never clipped
  def pad_box(box)
    h = box["ymax"] - box["ymin"]
    w = box["xmax"] - box["xmin"]
    pad_y = (h * 0.05).round
    pad_x = (w * 0.05).round

    {
      "ymin" => (box["ymin"] - pad_y).clamp(0, 999),
      "xmin" => (box["xmin"] - pad_x).clamp(0, 999),
      "ymax" => (box["ymax"] + pad_y).clamp(1, 1000),
      "xmax" => (box["xmax"] + pad_x).clamp(1, 1000)
    }
  end

  def crop_image(file_path, box)
    image = Vips::Image.new_from_file(file_path, access: :sequential)
    width = image.width
    height = image.height
    return nil if width < 20 || height < 20

    left = ((box["xmin"] / 1000.0) * width).round.clamp(0, width - 1)
    top = ((box["ymin"] / 1000.0) * height).round.clamp(0, height - 1)
    crop_w = (((box["xmax"] - box["xmin"]) / 1000.0) * width).round.clamp(1, width - left)
    crop_h = (((box["ymax"] - box["ymin"]) / 1000.0) * height).round.clamp(1, height - top)

    ImageProcessing::Vips
      .source(file_path)
      .crop(left, top, crop_w, crop_h)
      .resize_to_limit(400, 400)
      .convert("jpg")
      .call
  rescue StandardError => e
    Rails.logger.warn("[LicensePhotoCropper] Vips crop failed, falling back: #{e.message}")
    nil
  end

  def attach_generic_avatar
    return false unless GENERIC_AVATAR_PATH.exist?

    @visitor.badge_photo.attach(
      io: File.open(GENERIC_AVATAR_PATH, "rb"),
      filename: "generic_headshot.png",
      content_type: "image/png"
    )
    true
  rescue StandardError => e
    Rails.logger.error("[LicensePhotoCropper] Failed to attach generic avatar for user #{@visitor&.id}: #{e.class} #{e.message}")
    false
  end
end
