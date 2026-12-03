require "test_helper"

class AutoCheckoutJobTest < ActiveSupport::TestCase
  test "checks out all currently on-campus visitors with auto method" do
    v1 = User.create!(firstname: "Alice", lastname: "Smith")
    v2 = User.create!(firstname: "Bob", lastname: "Jones")

    active = Visit.create!(visitor: v1, status: "checked_in", checked_in_at: Time.zone.now - 2.hours)
    pending = Visit.create!(visitor: v2, status: "pending_review", alert_reason: "blacklist")

    count = AutoCheckoutJob.perform_now

    assert_equal 1, count
    active.reload
    pending.reload

    assert active.checked_out?
    assert_equal "auto", active.checkout_method
    assert_not_nil active.checked_out_at
    assert pending.pending_review?
  end
end
