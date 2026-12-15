require "test_helper"

class GeminiBudgetTest < ActiveSupport::TestCase
  setup do
    @orig_env = {
      "GEMINI_MAX_CALLS_PER_MINUTE" => ENV["GEMINI_MAX_CALLS_PER_MINUTE"],
      "GEMINI_MAX_CALLS_PER_HOUR" => ENV["GEMINI_MAX_CALLS_PER_HOUR"],
      "GEMINI_MAX_CALLS_PER_DAY" => ENV["GEMINI_MAX_CALLS_PER_DAY"]
    }
    ENV["GEMINI_MAX_CALLS_PER_MINUTE"] = "3"
    ENV["GEMINI_MAX_CALLS_PER_HOUR"] = "5"
    ENV["GEMINI_MAX_CALLS_PER_DAY"] = "8"
  end

  teardown do
    @orig_env.each { |k, v| ENV[k] = v }
  end

  test "enforces per-minute cap and records usage in ApiUsageLog" do
    3.times do
      result = GeminiBudget.reserve!(endpoint: "decisions")
      assert result.allowed?
    end

    blocked = GeminiBudget.reserve!(endpoint: "decisions")
    assert blocked.depleted?
    assert_equal :minute, blocked.window
    assert_equal 3, blocked.count
    assert_equal 3, blocked.limit
    assert_equal 3, ApiUsageLog.for_provider("gemini").count
  end

  test "enforces per-hour cap across calls older than a minute" do
    5.times do
      ApiUsageLog.create!(provider: "gemini", endpoint: "decisions", created_at: 10.minutes.ago)
    end

    blocked = GeminiBudget.reserve!(endpoint: "generate_content")
    assert blocked.depleted?
    assert_equal :hour, blocked.window
    assert_equal 5, blocked.count
    assert_equal 5, blocked.limit
  end

  test "enforces daily cap and ignores previous day calls" do
    ApiUsageLog.create!(provider: "gemini", endpoint: "decisions", created_at: 2.days.ago)
    8.times do
      ApiUsageLog.create!(provider: "gemini", endpoint: "decisions", created_at: Time.zone.now.beginning_of_day + 1.second)
    end

    assert GeminiBudget.daily_depleted?

    blocked = GeminiBudget.reserve!(endpoint: "decisions")
    assert blocked.depleted?
    assert_equal :day, blocked.window
    assert_equal 8, blocked.count
    assert_equal 8, blocked.limit
  end

  test "supports zero as an immediate kill switch" do
    ENV["GEMINI_MAX_CALLS_PER_DAY"] = "0"

    assert GeminiBudget.daily_depleted?
    blocked = GeminiBudget.reserve!(endpoint: "decisions")
    assert blocked.depleted?
    assert_equal :day, blocked.window
    assert_equal 0, ApiUsageLog.for_provider("gemini").count
  end

  test "summarizes rolling windows and endpoint counts for today" do
    ApiUsageLog.create!(provider: "gemini", endpoint: "decisions", created_at: Time.zone.now)
    ApiUsageLog.create!(provider: "gemini", endpoint: "generate_content", created_at: 5.minutes.ago)
    ApiUsageLog.create!(provider: "offenders_io", endpoint: "/sexoffender", created_at: Time.zone.now)

    summary = GeminiBudget.summary
    assert_equal 1, summary[:minute][:count]
    assert_equal 3, summary[:minute][:limit]
    assert_equal 2, summary[:hour][:count]
    assert_equal 5, summary[:hour][:limit]
    assert_equal 2, summary[:day][:count]
    assert_equal 8, summary[:day][:limit]
    assert_equal 1, summary[:decisions_today]
    assert_equal 1, summary[:cropper_today]
    assert_not summary[:depleted]
  end
end
