require "base64"
require "json"
require "net/http"
require "uri"

# Evaluates a live camera frame via Google's Gemini Decisions API (gemini-decision-2)
# to decide whether the front of a driver's license is framed, sharp, and ready for auto-capture.
class LicenseFrameEvaluator
  API_URL = "https://generativelanguage.googleapis.com/v1beta/decisions".freeze
  DEFAULT_MODEL = "gemini-decision-2".freeze

  THRESHOLDS = {
    "is_front_of_id" => 0.75,
    "fully_in_frame" => 0.65,
    "large_enough" => 0.65,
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
      instructions: "Is the entire ID card inside the image?",
      criteria: {
        true_description: "All four corners and the complete printed portrait are in the image. Slight tilt or fingers gripping a border are fine.",
        false_description: "A corner or part of the card extends outside the image, or the printed portrait is clipped."
      }
    },
    "large_enough" => {
      type: "noul",
      instructions: "Does the card span at least 55% of the image width?",
      criteria: {
        true_description: "The card spans at least 55% of the image width, large enough to crop a badge portrait.",
        false_description: "No card is present or the card spans less than 55% of the image width."
      }
    },
    "portrait_clear" => {
      type: "noul",
      instructions: "Is the primary printed portrait on the ID card clear enough to print as a visitor badge photo? Ignore small watermark portraits.",
      criteria: {
        true_description: "The face in the ID portrait is reasonably in focus, recognizable, and not covered by a finger or heavy glare. Fingers holding the card edges/corners away from the face and minor reflections elsewhere on the card are fine.",
        false_description: "The portrait face is severely blurry/unrecognizable, washed out by bright glare across the face, too dark to see features, or covered by a finger/thumb."
      }
    },
    "coaching_hint" => {
      type: "choice",
      instructions: "Choose the single best short instruction for a kiosk visitor holding up their driver's license so we can crop their portrait photo. Hand-held cards with fingers on the edges and visible background are normal and ready as long as the portrait face is clear and in frame.",
      criteria: {
        "ready" => "Front of ID card is visible (even if hand-held with background or slight tilt), all four corners are in frame, the card spans at least 55% of the image width, and the portrait face is completely in frame, recognizable, and unobstructed.",
        "show_id" => "No ID card is visible in the frame yet.",
        "flip_to_front" => "The back of the ID card (barcode/magnetic stripe side) is shown instead of the front with the portrait photo.",
        "move_closer" => "The ID card is visible but too small or far away to get a clear portrait crop.",
        "move_back" => "The ID card is too close and part of the card is cut off at the edge.",
        "center_card" => "The ID card is far off-center so a corner is clipped or nearly out of frame.",
        "hold_still" => "The portrait photo on the ID card is severely motion-blurred or out of focus.",
        "reduce_glare" => "Bright reflection or glare directly across the portrait face makes it unreadable.",
        "uncover_photo" => "A finger, thumb, or object is directly covering the portrait face on the card."
      }
    }
  }.freeze

  def self.configured?
    return false unless ENV["AUTO_CAPTURE_ENABLED"].to_s.strip.casecmp?("true")

    adapter_name == "mock" || (adapter_name == "gemini" && ENV["GEMINI_API_KEY"].present?)
  end

  def self.available?
    return false unless configured?

    adapter_name == "mock" || !GeminiBudget.daily_depleted?
  end

  def self.adapter_name
    return ENV["AUTO_CAPTURE_ADAPTER"].to_s.strip.downcase if ENV["AUTO_CAPTURE_ADAPTER"].present?
    return "gemini" if ENV["GEMINI_API_KEY"].present?

    "disabled"
  end

  def self.evaluate(image_bytes:, content_type: "image/jpeg")
    new.evaluate(image_bytes:, content_type:)
  end

  def initialize(http_client: nil)
    @http_client = http_client
  end

  def evaluate(image_bytes:, content_type: "image/jpeg")
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    unless self.class.configured?
      return { ready: false, disabled: true, hint: nil, message: nil, scores: {}, duration_ms: 0, error: nil }
    end

    if self.class.adapter_name == "mock"
      return mock_result(started)
    end

    evaluate_with_gemini(image_bytes, content_type, started)
  rescue StandardError => e
    # Provider bodies and parsing exceptions can contain image data.
    Rails.logger.warn("[LicenseFrameEvaluator] Decision check failed (#{e.class})")
    failure("unavailable", started)
  end

  private

  def failure(code, started)
    { ready: false, disabled: false, error: code, duration_ms: elapsed_ms(started) }
  end

  def evaluate_with_gemini(image_bytes, content_type, started)
    budget = GeminiBudget.reserve!(endpoint: "decisions")
    if budget.depleted?
      Rails.logger.warn("[LicenseFrameEvaluator] Gemini safety limit reached (#{budget.window}: #{budget.count}/#{budget.limit})")
      return { ready: false, disabled: true, hint: nil, message: nil, scores: {}, duration_ms: elapsed_ms(started), error: "budget_exceeded" }
    end

    payload = build_payload(image_bytes, content_type)
    response = post_json(URI(API_URL), payload, headers: { "x-goog-api-key" => ENV.fetch("GEMINI_API_KEY") })

    if response["error"].present?
      status = response.dig("error", "code").to_i
      Rails.logger.warn("[LicenseFrameEvaluator] Decision request failed (HTTP #{status})")
      permanent = (400..499).cover?(status) && ![ 408, 429 ].include?(status)
      return failure(permanent ? "configuration_error" : "unavailable", started)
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
    return failure("invalid_response", started) unless answers.is_a?(Hash)

    scores = {}
    THRESHOLDS.each_key do |key|
      answer = answers[key]
      value = answer["noul"] if answer.is_a?(Hash)
      return failure("invalid_response", started) unless value.is_a?(Numeric) && value.between?(0, 1)

      scores[key.to_sym] = value
    end

    raw_hint = answers.dig("coaching_hint", "choice").to_s
    scores[:coaching_hint] = raw_hint.presence_in(HINT_MESSAGES.keys)
    failed = THRESHOLDS.find { |key, threshold| scores.fetch(key.to_sym) < threshold }
    hint = if failed.nil?
      "ready"
    elsif raw_hint != "ready" && HINT_MESSAGES.key?(raw_hint)
      raw_hint
    else
      { "is_front_of_id" => "show_id", "fully_in_frame" => "center_card",
        "large_enough" => "move_closer", "portrait_clear" => "hold_still" }.fetch(failed.first)
    end

    {
      ready: failed.nil?,
      disabled: false,
      hint: hint,
      message: failed.nil? ? "ID detected — capturing..." : HINT_MESSAGES.fetch(hint),
      scores: scores,
      duration_ms: elapsed_ms(started),
      error: nil
    }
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
        large_enough: 0.92,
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
    http.open_timeout = 1
    http.write_timeout = 1
    http.read_timeout = 3

    req = Net::HTTP::Post.new(uri.request_uri)
    req["Content-Type"] = "application/json"
    headers.each { |k, v| req[k] = v }
    req.body = JSON.generate(payload)

    res = http.request(req)
    return { "error" => { "code" => res.code.to_i } } unless res.is_a?(Net::HTTPSuccess)

    JSON.parse(res.body)
  end

  def elapsed_ms(started)
    ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
  end
end
