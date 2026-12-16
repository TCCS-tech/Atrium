require "test_helper"

class LicenseFrameEvaluatorTest < ActiveSupport::TestCase
  setup do
    @orig_env = {
      "GEMINI_API_KEY" => ENV["GEMINI_API_KEY"],
      "GEMINI_DECISION_MODEL" => ENV["GEMINI_DECISION_MODEL"],
      "AUTO_CAPTURE_ENABLED" => ENV["AUTO_CAPTURE_ENABLED"],
      "AUTO_CAPTURE_ADAPTER" => ENV["AUTO_CAPTURE_ADAPTER"]
    }
    ENV["GEMINI_API_KEY"] = "test-gemini-key"
    ENV["GEMINI_DECISION_MODEL"] = nil
    ENV["AUTO_CAPTURE_ENABLED"] = "true"
    ENV["AUTO_CAPTURE_ADAPTER"] = nil
  end

  teardown do
    @orig_env.each { |k, v| ENV[k] = v }
  end

  test "availability respects GEMINI_API_KEY, AUTO_CAPTURE_ENABLED, and mock adapter" do
    assert LicenseFrameEvaluator.available?

    ENV["AUTO_CAPTURE_ENABLED"] = nil
    assert_not LicenseFrameEvaluator.available?

    ENV["AUTO_CAPTURE_ENABLED"] = "false"
    assert_not LicenseFrameEvaluator.available?

    ENV["AUTO_CAPTURE_ENABLED"] = "true"
    ENV["GEMINI_API_KEY"] = ""
    assert_not LicenseFrameEvaluator.available?

    ENV["AUTO_CAPTURE_ADAPTER"] = "mock"
    assert LicenseFrameEvaluator.available?
  end

  test "sends properly formatted Decisions API request and returns ready when all thresholds pass" do
    captured = {}
    fake_http = lambda do |uri, payload, headers|
      captured[:uri] = uri.to_s
      captured[:payload] = payload
      captured[:headers] = headers
      {
        "answers" => {
          "is_front_of_id" => { "type" => "noul", "noul" => 0.96, "confidence" => 0.96 },
          "fully_in_frame" => { "type" => "noul", "noul" => 0.91, "confidence" => 0.91 },
          "large_enough" => { "type" => "noul", "noul" => 0.82 },
          "portrait_clear" => { "type" => "noul", "noul" => 0.88, "confidence" => 0.88 },
          "coaching_hint" => { "type" => "choice", "choice" => "ready", "confidence" => 0.93 }
        }
      }
    end

    result = LicenseFrameEvaluator.new(http_client: fake_http).evaluate(
      image_bytes: "fake-jpeg-bytes",
      content_type: "image/jpeg"
    )

    assert_equal LicenseFrameEvaluator::API_URL, captured[:uri]
    assert_equal "test-gemini-key", captured[:headers]["x-goog-api-key"]
    assert_equal "gemini-decision-2", captured[:payload][:model]
    assert_equal "image", captured[:payload][:input][0][:type]
    assert_equal "image/jpeg", captured[:payload][:input][0][:mime_type]
    assert_equal Base64.strict_encode64("fake-jpeg-bytes"), captured[:payload][:input][0][:data]
    assert_equal %w[is_front_of_id fully_in_frame large_enough portrait_clear coaching_hint], captured[:payload][:questions].keys

    assert result[:ready]
    assert_not result[:disabled]
    assert_equal "ready", result[:hint]
    assert_nil result[:error]
    assert_equal 0.96, result[:scores][:is_front_of_id]
  end

  test "accepts hand-held frames with realistic moderate confidence scores" do
    fake_http = lambda do |_uri, _payload, _headers|
      {
        "answers" => {
          "is_front_of_id" => { "type" => "noul", "noul" => 0.78 },
          "fully_in_frame" => { "type" => "noul", "noul" => 0.68 },
          "large_enough" => { "type" => "noul", "noul" => 0.82 },
          "portrait_clear" => { "type" => "noul", "noul" => 0.70 },
          "coaching_hint" => { "type" => "choice", "choice" => "ready" }
        }
      }
    end

    result = LicenseFrameEvaluator.new(http_client: fake_http).evaluate(image_bytes: "bytes")

    assert result[:ready]
    assert_equal "ready", result[:hint]
  end

  test "returns coaching hint when frame fails thresholds" do
    fake_http = lambda do |_uri, _payload, _headers|
      {
        "answers" => {
          "is_front_of_id" => { "type" => "noul", "noul" => 0.12, "confidence" => 0.88 },
          "fully_in_frame" => { "type" => "noul", "noul" => 0.82, "confidence" => 0.82 },
          "large_enough" => { "type" => "noul", "noul" => 0.82 },
          "portrait_clear" => { "type" => "noul", "noul" => 0.40, "confidence" => 0.60 },
          "coaching_hint" => { "type" => "choice", "choice" => "flip_to_front", "confidence" => 0.91 }
        }
      }
    end

    result = LicenseFrameEvaluator.new(http_client: fake_http).evaluate(image_bytes: "bytes")

    assert_not result[:ready]
    assert_equal "flip_to_front", result[:hint]
    assert_equal "Flip to the front of your license", result[:message]
  end

  test "falls back to lowest failing check hint when coaching_hint is ready but threshold fails" do
    fake_http = lambda do |_uri, _payload, _headers|
      {
        "answers" => {
          "is_front_of_id" => { "type" => "noul", "noul" => 0.91 },
          "fully_in_frame" => { "type" => "noul", "noul" => 0.89 },
          "large_enough" => { "type" => "noul", "noul" => 0.82 },
          "portrait_clear" => { "type" => "noul", "noul" => 0.55 },
          "coaching_hint" => { "type" => "choice", "choice" => "ready" }
        }
      }
    end

    result = LicenseFrameEvaluator.new(http_client: fake_http).evaluate(image_bytes: "bytes")

    assert_not result[:ready]
    assert_equal "hold_still", result[:hint]
    assert_equal "Hold still — focusing...", result[:message]
  end

  test "handles Gemini API errors gracefully without raising" do
    fake_http = lambda do |_uri, _payload, _headers|
      { "error" => { "code" => 400, "message" => "Invalid image data" } }
    end

    result = LicenseFrameEvaluator.new(http_client: fake_http).evaluate(image_bytes: "bad")

    assert_not result[:ready]
    assert_not result[:disabled]
    assert_equal "configuration_error", result[:error]
    assert_not_includes result.to_json, "Invalid image data"
  end

  test "backs off on transient provider failures" do
    [ 408, 429, 503 ].each do |status|
      client = ->(*) { { "error" => { "code" => status } } }
      result = LicenseFrameEvaluator.new(http_client: client).evaluate(image_bytes: "test")
      assert_equal "unavailable", result[:error]
    end
  end

  test "rejects missing or invalid probabilities instead of coaching on incomplete results" do
    [ nil, {}, { "noul" => "0.92" }, { "noul" => 1.01 } ].each do |bad_answer|
      result = evaluate_answers("large_enough" => bad_answer)
      assert_not result[:ready]
      assert_equal "invalid_response", result[:error]
    end
  end

  test "compares full precision scores before display rounding" do
    result = evaluate_answers("is_front_of_id" => { "noul" => 0.7496 })
    assert_not result[:ready]
    assert_equal "show_id", result[:hint]
    assert_equal 0.7496, result[:scores][:is_front_of_id]
  end

  test "a small but otherwise well framed card gets move closer coaching" do
    result = evaluate_answers("large_enough" => { "noul" => 0.64 })
    assert_not result[:ready]
    assert_equal "move_closer", result[:hint]
  end

  test "returns disabled when API key is missing and adapter is not mock" do
    ENV["GEMINI_API_KEY"] = ""

    result = LicenseFrameEvaluator.evaluate(image_bytes: "bytes")

    assert_not result[:ready]
    assert result[:disabled]
  end

  test "blocks Gemini call when safety budget is depleted" do
    orig_minute = ENV["GEMINI_MAX_CALLS_PER_MINUTE"]
    ENV["GEMINI_MAX_CALLS_PER_MINUTE"] = "0"

    called = false
    fake_http = ->(*) { called = true; {} }
    result = LicenseFrameEvaluator.new(http_client: fake_http).evaluate(image_bytes: "bytes")

    assert_not called
    assert_not result[:ready]
    assert result[:disabled]
    assert_equal "budget_exceeded", result[:error]
  ensure
    ENV["GEMINI_MAX_CALLS_PER_MINUTE"] = orig_minute
  end

  test "availability disables gemini auto-capture when daily budget is exhausted" do
    orig_day = ENV["GEMINI_MAX_CALLS_PER_DAY"]
    ENV["GEMINI_MAX_CALLS_PER_DAY"] = "0"

    assert_not LicenseFrameEvaluator.available?

    ENV["AUTO_CAPTURE_ADAPTER"] = "mock"
    assert LicenseFrameEvaluator.available?
  ensure
    ENV["GEMINI_MAX_CALLS_PER_DAY"] = orig_day
  end

  private

  def evaluate_answers(overrides)
    answers = LicenseFrameEvaluator::THRESHOLDS.transform_values { |value| { "noul" => value } }
    client = ->(*) { { "answers" => answers.merge(overrides) } }
    LicenseFrameEvaluator.new(http_client: client).evaluate(image_bytes: "test")
  end
end
