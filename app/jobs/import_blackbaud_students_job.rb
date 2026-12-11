class ImportBlackbaudStudentsJob < ApplicationJob
  queue_as :default

  def perform
    client = Blackbaud::Client.new
    unless client.configured? && client.connected?
      Rails.logger.info("[ImportBlackbaudStudentsJob] Skipped — Blackbaud SKY API not configured or not connected.")
      return
    end

    Blackbaud::StudentImport.perform!(client:)
  end
end
