require "test_helper"

class ApiUsageLogTest < ActiveSupport::TestCase
  test "calculates monthly offenders usage and overage cost at $0.20 per call above 50" do
    # Previous month call should not count toward this month's quota
    ApiUsageLog.create!(provider: "offenders_io", endpoint: "/sexoffender", created_at: 2.months.ago)

    53.times { ApiUsageLog.record!(provider: "offenders_io", endpoint: "/sexoffender") }

    summary = ApiUsageLog.monthly_offenders_summary
    assert_equal 53, summary[:count]
    assert_equal 50, summary[:free_limit]
    assert_equal 0, summary[:remaining_free]
    assert_equal 3, summary[:billable_calls]
    assert_in_delta 0.60, summary[:estimated_cost], 0.001
  end
end
