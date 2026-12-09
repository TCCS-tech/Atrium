class ScheduledAutoCheckoutJob < ApplicationJob
  queue_as :default

  def perform(visit_id, expected_timestamp)
    visit = Visit.find_by(id: visit_id)
    return unless visit&.checked_in?
    return if visit.auto_checkout_at.blank?
    return unless visit.auto_checkout_at.to_i == expected_timestamp.to_i

    visit.check_out!(method: "auto")
    Rails.logger.info("[ScheduledAutoCheckoutJob] Auto checked out visit ##{visit.id} (#{visit.visitor.full_name}) at #{Time.zone.now}")
  end
end
