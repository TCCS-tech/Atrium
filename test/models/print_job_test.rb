require "test_helper"

class PrintJobTest < ActiveSupport::TestCase
  setup do
    @visitor = User.create!(
      firstname: "Jane",
      lastname: "Doe",
      role: "visitor",
      user_type: "guardian",
      phone: "760-555-1212"
    )
    @visit = Visit.create!(
      visitor: @visitor,
      status: "checked_in",
      location: "elementary",
      checked_in_at: Time.zone.now
    )
  end

  test "enqueue_for_visit! creates a pending job scoped to visit location" do
    job = PrintJob.enqueue_for_visit!(@visit)

    assert job.persisted?
    assert_equal "elementary", job.location
    assert job.pending?
    assert_equal @visit, job.visit
  end

  test "claim_next_for! claims only matching location and expires stale jobs" do
    stale = PrintJob.create!(visit: @visit, location: "elementary", status: "pending", created_at: 10.minutes.ago)
    fresh = PrintJob.create!(visit: @visit, location: "elementary", status: "pending")
    other = PrintJob.create!(visit: @visit, location: "secondary", status: "pending")

    claimed = PrintJob.claim_next_for!("elementary")

    assert_equal fresh.id, claimed.id
    assert claimed.claimed?
    assert_equal "expired", stale.reload.status
    assert other.reload.pending?
    assert_nil PrintJob.claim_next_for!("elementary")
  end

  test "mark_printed! updates both job and visit badge_printed_at" do
    job = PrintJob.enqueue_for_visit!(@visit)
    assert_nil @visit.badge_printed_at

    job.mark_printed!

    assert job.printed?
    assert_not_nil job.printed_at
    assert_not_nil @visit.reload.badge_printed_at
  end

  test "CheckIn.perform! auto-enqueues a print job when cleared" do
    with_agent_adapter do
      assert_difference -> { PrintJob.where(location: "gate").count }, 1 do
        visit = Visit::CheckIn.perform!(@visitor, location: "gate")
        assert visit.checked_in?
      end
    end
  end

  test "override_and_allow! auto-enqueues a print job" do
    admin = User.create!(firstname: "Admin", lastname: "User", role: "admin", email: "admin-print@tccs.org")
    flagged = Visit.create!(visitor: @visitor, status: "pending_review", location: "secondary", alert_reason: "blacklist")

    with_agent_adapter do
      assert_difference -> { PrintJob.where(location: "secondary").count }, 1 do
        flagged.override_and_allow!(admin: admin, note: "Verified in person")
      end
    end
  end

  test "per-location print mode allows mixing agent and iPad AirPrint locations" do
    AppSetting.set_print_mode!("elementary", "agent")
    AppSetting.set_print_mode!("gate", "browser")

    assert BadgePrinter.agent_mode?("elementary")
    assert_not BadgePrinter.agent_mode?("gate")

    assert_difference -> { PrintJob.where(location: "elementary").count }, 1 do
      Visit::CheckIn.perform!(@visitor, location: "elementary")
    end

    assert_no_difference -> { PrintJob.where(location: "gate").count } do
      Visit::CheckIn.perform!(@visitor, location: "gate")
    end

    AppSetting.set_print_mode!("secondary", "disabled")
    assert BadgePrinter.disabled_mode?("secondary")
    assert_no_difference -> { PrintJob.where(location: "secondary").count } do
      Visit::CheckIn.perform!(@visitor, location: "secondary")
    end
  end

  test "prune! keeps only the newest finished jobs and never deletes pending jobs" do
    5.times { PrintJob.create!(visit: @visit, location: "elementary", status: "printed") }
    pending_job = PrintJob.create!(visit: @visit, location: "elementary", status: "pending")

    deleted = PrintJob.prune!(keep: 3)

    assert_equal 3, deleted
    assert_equal 3, PrintJob.count
    assert PrintJob.exists?(pending_job.id)
  end

  private

  def with_agent_adapter
    previous = ENV["BADGE_PRINTER_ADAPTER"]
    ENV["BADGE_PRINTER_ADAPTER"] = "agent"
    yield
  ensure
    ENV["BADGE_PRINTER_ADAPTER"] = previous
  end
end
