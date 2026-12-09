class SyncOnerosterUsersJob < ApplicationJob
  queue_as :default

  def perform
    unless Oneroster::Client.new.configured?
      Rails.logger.info("[SyncOnerosterUsersJob] Skipped — ONEROSTER_API_KEY/SECRET not configured.")
      return
    end

    Oneroster::Sync.perform!
  end
end
