require "test_helper"

class VisitorScreeningTest < ActiveSupport::TestCase
  test "clears normal visitor and checks them in" do
    visitor = User.create!(firstname: "Grace", lastname: "Hopper", user_type: "guardian")
    visit = Visit::CheckIn.perform!(visitor)

    assert visit.checked_in?
    assert_not visit.flagged?
    assert_not_nil visit.checked_in_at
  end

  test "flags blacklisted visitor as pending_review" do
    BlacklistEntry.create!(firstname: "Marcus", lastname: "Vance", notes: "Call Principal")
    visitor = User.create!(firstname: "marcus", lastname: "vance")

    visit = Visit::CheckIn.perform!(visitor)

    assert visit.pending_review?
    assert_equal "blacklist", visit.alert_reason
    assert_equal "Call Principal", visit.alert_details.dig("blacklist_matches", 0, "notes")
  end

  test "flags static demo offender match without calling live API" do
    original_adapter = ENV["SEX_OFFENDER_ADAPTER"]
    ENV["SEX_OFFENDER_ADAPTER"] = "offenders_io"

    visitor = User.create!(firstname: "Offender", lastname: "Demo")
    visit = Visit::CheckIn.perform!(visitor)

    assert visit.pending_review?
    assert_equal "sex_offender", visit.alert_reason
    assert_equal "demo_static", visit.sex_offender_raw_response["provider"]
    assert_equal 1, visit.sex_offender_raw_response["offenders"].size
    assert_equal true, visit.sex_offender_raw_response["offenders"].first["isPredator"]
  ensure
    ENV["SEX_OFFENDER_ADAPTER"] = original_adapter
  end

  test "flags both when visitor matches blacklist and sex offender registry" do
    BlacklistEntry.create!(firstname: "Test", lastname: "Offender")
    visitor = User.create!(firstname: "Test", lastname: "Offender")

    visit = Visit::CheckIn.perform!(visitor)

    assert visit.pending_review?
    assert_equal "both", visit.alert_reason
  end

  test "skips sex offender API when disabled by admin, but never skips local blacklist" do
    AppSetting.set_sex_offender_check!(false)

    # Offender-named visitor is NOT flagged by API when disabled, and status is recorded as skipped
    normal = User.create!(firstname: "Demo", lastname: "Offender")
    visit = Visit::CheckIn.perform!(normal)
    assert visit.checked_in?
    assert_equal "skipped", visit.sex_offender_raw_response["status"]
    assert_equal "skipped", visit.alert_details["sex_offender_status"]

    # Local blacklist is NEVER skipped
    BlacklistEntry.create!(firstname: "Blocked", lastname: "Person", notes: "Do not admit")
    blocked = User.create!(firstname: "Blocked", lastname: "Person")
    blocked_visit = Visit::CheckIn.perform!(blocked)
    assert blocked_visit.pending_review?
    assert_equal "blacklist", blocked_visit.alert_reason
    assert_equal "skipped", blocked_visit.sex_offender_raw_response["status"]
  ensure
    AppSetting.set_sex_offender_check!(true)
  end
end
