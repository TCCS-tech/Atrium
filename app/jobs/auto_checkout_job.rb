class AutoCheckoutJob < ApplicationJob
  queue_as :default

  def perform
    checked_out_count = 0

    Visit.on_campus.find_each do |visit|
      visit.check_out!(method: "auto")
      checked_out_count += 1
    end

    Rails.logger.info("[AutoCheckoutJob] Auto checked out #{checked_out_count} visitor(s) at #{Time.zone.now}")
    checked_out_count
  end
end
