class PruneScanTelemetryJob < ApplicationJob
  queue_as :default

  def perform
    deleted = ScanTelemetryEvent.prune_expired!
    Rails.logger.info("[PruneScanTelemetryJob] Deleted #{deleted} scan telemetry event(s) older than 30 days.")
    deleted
  end
end
