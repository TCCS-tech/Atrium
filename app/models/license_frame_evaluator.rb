require "base64"
require "json"
require "net/http"
require "uri"

# Evaluates a live camera frame via Google's Gemini Decisions API (gemini-decision-1)
# to decide whether the front of a driver's license is framed, sharp, and ready for auto-capture.
class LicenseFrameEvaluator
  API_URL = "https://generativelanguage.googleapis.com/v1beta/decisions".freeze
  DEFAULT_MODEL = "gemini-decision-1".freeze

  THRESHOLDS = {
    "is_front_of_id" => 0.75,
    "fully_in_frame" => 0.65,
    "portrait_clear" => 0.65
  }.freeze

  HINT_MESSAGES = {
    "ready" => "Hold still...",
    "show_id" => "Hold the front of your license in view",
    "flip_to_front" => "Flip to the front of your license",
    "move_closer" => "Move your license closer",
    "move_back" => "Move your license slightly back",
    "center_card" => "Center your license inside the box",
    "hold_still" => "Hold still — focusing...",
    "reduce_glare" => "Tilt slightly to reduce glare",
    "uncover_photo" => "Keep fingers off the photo"
  }.freeze

  QUESTIONS = {
    "is_front_of_id" => {
      type: "noul",
      instructions: "Is this image showing the FRONT side of a physical government-issued driver's license or photo ID card (which may be held in a person's hand with background visible)?",
      criteria: {
        true_description: "The front of a physical driver's license or photo ID card with a printed portrait photo is visible. Hand-held cards, fingers gripping the edges, slight tilt/angle, and room/desk background are completely fine.",
        false_description: "No ID card is present, only the back/barcode side is shown, or a live person's face is shown directly instead of a physical ID card."
      }
    },
    "fully_in_frame" => {
      type: "noul",
      instructions: "Is the ID card large enough and framed well enough to crop a clean visitor badge portrait? The card does NOT need to fill the whole image or sit flat.",
      criteria: {
        true_description: "The ID card is at least roughly one-third of the image width and the entire printed portrait headshot is inside the frame. Hand-holding, visible background, slight angle, or fingers gripping the card border are fine.",
        false_description: "The ID card is very small/far away, mostly outside the frame, or the printed portrait headshot itself is cut off by the edge of the image."
      }
    },
    "portrait_clear" => {
      type: "noul",
      instructions: "Is the printed portrait headshot on the ID card recognizable and usable as a visitor badge photo?",
      criteria: {
        true_description: "The face in the ID portrait is reasonably in focus, recognizable, and not covered by a finger or heavy glare. Fingers holding the card edges/corners away from the face and minor reflections elsewhere on the card are fine.",
        false_description: "The portrait face is severely blurry/unrecognizable, washed out by bright glare across the face, too dark to see features, or covered by a finger/thumb."
      }
    },
    "coaching_hint" => {
      type: "choice",
      instructions: "Choose the single best short instruction for a kiosk visitor holding up their driver's license so we can crop their portrait photo. Hand-held cards with fingers on the edges and visible background are normal and ready as long as the portrait face is clear and in frame.",
      criteria: {
        "ready" => "Front of ID card is visible (even if hand-held with background or slight tilt), reasonably sized, and the portrait face is completely in frame, recognizable, and unobstructed.",
        "show_id" => "No ID card is visible in the frame yet.",
        "flip_to_front" => "The back of the ID card (barcode/magnetic stripe side) is shown instead of the front with the portrait photo.",
        "move_closer" => "The ID card is visible but too small or far away to get a clear portrait crop.",
        "move_back" => "The ID card is too close and the portrait photo is cut off at the edge.",
        "center_card" => "The ID card is far off-center so the portrait photo is clipped or nearly out of frame.",
        "hold_still" => "The portrait photo on the ID card is severely motion-blurred or out of focus.",
        "reduce_glare" => "Bright reflection or glare directly across the portrait face makes it unreadable.",
        "uncover_photo" => "A finger, thumb, or object is directly covering the portrait face on the card."
      }
    }
  }.freeze

  def self.available?
    return false if disabled_by_env?

    adapter_name == "mock" || (adapter_name == "gemini" && ENV["GEMINI_API_KEY"].present?)
  end

  def self.adapter_name
    return ENV["AUTO_CAPTURE_ADAPTER"].to_s.strip.downcase if ENV["AUTO_CAPTURE_ADAPTER"].present?
    return "gemini" if ENV["GEMINI_API_KEY"].present?

    "disabled"
  end

  def self.disabled_by_env?
    raw = ENV["AUTO_CAPTURE_ENABLED"]
    return false if raw.nil? || raw.strip.empty?

    !ActiveModel::Type::Boolean.new.cast(raw)
  end

  def self.evaluate(image_bytes:, content_type: "image/jpeg")
    new.evaluate(image_bytes:, content_type:)
  end

  def initialize(http_client: nil)
    @http_client = http_client
  end

  def evaluate(image_bytes:, content_type: "image/jpeg")
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    unless self.class.available?
      return { ready: false, disabled: true, hint: nil, message: nil, scores: {}, duration_ms: 0, error: nil }
    end

    if self.class.adapter_name == "mock"
      return mock_result(started)
    end

    evaluate_with_gemini(image_bytes, content_type, started)
  rescue StandardError => e
    Rails.logger.warn("[LicenseFrameEvaluator] Decision check failed: #{e.class} #{e.message}")
    {
      ready: false,
      disabled: false,
      hint: nil,
      message: nil,
      scores: {},
      duration_ms: elapsed_ms(started),
      error: e.message
    }
  end

  private

  def evaluate_with_gemini(image_bytes, content_type, started)
    api_key = ENV["GEMINI_API_KEY"]
    if api_key.blank?
      return { ready: false, disabled: true, hint: nil, message: nil, scores: {}, duration_ms: 0, error: "Missing GEMINI_API_KEY" }
    end

    payload = build_payload(image_bytes, content_type)
    response = post_json(URI(API_URL), payload, headers: { "x-goog-api-key" => api_key })

    if response["error"].present?
      msg = response.dig("error", "message") || response["error"].to_s
      return {
        ready: false,
        disabled: false,
        hint: nil,
        message: nil,
        scores: {},
        duration_ms: elapsed_ms(started),
        error: "Gemini Decisions API: #{msg}"
      }
    end

    parse_answers(response["answers"], started)
  end

  def build_payload(image_bytes, content_type)
    {
      model: ENV.fetch("GEMINI_DECISION_MODEL", DEFAULT_MODEL),
      input: [
        {
          type: "image",
          mime_type: content_type.presence || "image/jpeg",
          data: Base64.strict_encode64(image_bytes)
        }
      ],
      questions: QUESTIONS
    }
  end

  def parse_answers(answers, started)
    unless answers.is_a?(Hash)
      return {
        ready: false,
        disabled: false,
        hint: nil,
        message: nil,
        scores: {},
        duration_ms: elapsed_ms(started),
        error: "Unexpected Gemini Decisions response format"
      }
    end

    front_score = extract_noul(answers, "is_front_of_id")
    frame_score = extract_noul(answers, "fully_in_frame")
    clear_score = extract_noul(answers, "portrait_clear")
    raw_hint = answers.dig("coaching_hint", "choice").to_s

    scores = {
      is_front_of_id: front_score,
      fully_in_frame: frame_score,
      portrait_clear: clear_score,
      coaching_hint: raw_hint.presence
    }

    ready = front_score >= THRESHOLDS["is_front_of_id"] &&
            frame_score >= THRESHOLDS["fully_in_frame"] &&
            clear_score >= THRESHOLDS["portrait_clear"]

    hint = if ready
      "ready"
    else
      resolve_coaching_hint(raw_hint, front_score:, frame_score:, clear_score:)
    end

    {
      ready: ready,
      disabled: false,
      hint: hint,
      message: ready ? "ID detected — capturing..." : HINT_MESSAGES.fetch(hint, HINT_MESSAGES["show_id"]),
      scores: scores,
      duration_ms: elapsed_ms(started),
      error: nil
    }
  end

  def extract_noul(answers, key)
    value = answers.dig(key, "noul")
    return 0.0 if value.nil?

    value.to_f.round(3)
  end

  def resolve_coaching_hint(raw_hint, front_score:, frame_score:, clear_score:)
    return raw_hint if raw_hint.present? && raw_hint != "ready" && HINT_MESSAGES.key?(raw_hint)

    if front_score < THRESHOLDS["is_front_of_id"]
      "show_id"
    elsif frame_score < THRESHOLDS["fully_in_frame"]
      "center_card"
    elsif clear_score < THRESHOLDS["portrait_clear"]
      "hold_still"
    else
      "show_id"
    end
  end

  def mock_result(started)
    {
      ready: true,
      disabled: false,
      hint: "ready",
      message: "ID detected — capturing...",
      scores: {
        is_front_of_id: 0.96,
        fully_in_frame: 0.94,
        portrait_clear: 0.95,
        coaching_hint: "ready"
      },
      duration_ms: elapsed_ms(started),
      error: nil
    }
  end

  def post_json(uri, payload, headers: {})
    return @http_client.call(uri, payload, headers) if @http_client

    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 3
    http.read_timeout = 6

    req = Net::HTTP::Post.new(uri.request_uri)
    req["Content-Type"] = "application/json"
    headers.each { |k, v| req[k] = v }
    req.body = JSON.generate(payload)

    res = http.request(req)
    JSON.parse(res.body)
  end

  def elapsed_ms(started)
    ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
  end
end
