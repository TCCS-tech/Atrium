class Blackbaud::StudentImport
  STALE_RUN_TIMEOUT = 10.minutes

  def self.perform!(client: Blackbaud::Client.new)
    new(client:).perform!
  end

  def self.running?
    status = AppSetting.blackbaud_import_status
    return false unless status["status"] == "running"

    updated_at = status["updated_at"].present? ? Time.zone.parse(status["updated_at"]) : nil
    return false if updated_at.nil?

    updated_at > STALE_RUN_TIMEOUT.ago
  rescue ArgumentError
    false
  end

  def self.mark_queued!
    now = Time.zone.now
    AppSetting.save_blackbaud_import_status!(
      "status" => "running",
      "started_at" => now.iso8601,
      "finished_at" => nil,
      "pages_processed" => 0,
      "upserted_count" => 0,
      "archived_count" => 0,
      "error" => nil,
      "logs" => [ format_log_line("Queued Blackbaud student import...", now) ]
    )
  end

  def self.format_log_line(message, time = Time.zone.now)
    "[#{time.strftime('%H:%M:%S')}] #{message}"
  end

  def initialize(client: Blackbaud::Client.new)
    @client = client
    @state = {
      "status" => "running",
      "started_at" => nil,
      "finished_at" => nil,
      "pages_processed" => 0,
      "upserted_count" => 0,
      "archived_count" => 0,
      "error" => nil,
      "logs" => []
    }
  end

  def perform!
    sync_started_at = Time.zone.now
    started_monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    @state["started_at"] = sync_started_at.iso8601

    role_id = Blackbaud::ROLES.fetch(:student)
    role_name = Blackbaud::ROLE_NAMES.fetch(role_id)

    skipped_count = 0
    missing_dob_count = 0
    missing_email_count = 0

    log!("Starting Blackbaud student import (role #{role_id}: #{role_name})...")

    on_refresh = -> { log!("Refreshing Blackbaud OAuth 2.0 access token...") }

    @client.each_user_page(role_id: role_id, on_refresh: on_refresh) do |users, page, _url|
      @state["pages_processed"] = page
      rows = []

      users.each do |raw|
        row, stats = map_student(raw, sync_started_at)
        if row.nil?
          skipped_count += 1
          next
        end

        missing_dob_count += 1 if stats[:missing_dob]
        missing_email_count += 1 if stats[:missing_email]
        rows << row
      end

      rows.uniq! { |r| r[:bb_id] }

      if rows.any?
        BlackbaudStudent.upsert_all(
          rows,
          unique_by: :bb_id,
          update_only: %i[firstname lastname dob email archived updated_at],
          record_timestamps: false
        )
        @state["upserted_count"] += rows.size
      end

      log!("Page #{page}: fetched #{users.size} student(s), upserted #{rows.size} (total: #{@state['upserted_count']})")
    end

    # Only archive missing records AFTER all pages succeed (prevents partial-import data loss)
    log!("All pages fetched. Archiving student records not present in this import...")
    archived_count = BlackbaudStudent
      .where(archived: nil)
      .where("updated_at < ?", sync_started_at)
      .update_all(archived: sync_started_at, updated_at: sync_started_at)

    @state["archived_count"] = archived_count
    log!("Archived #{archived_count} missing student record(s).")

    notes = []
    notes << "#{skipped_count} skipped (missing required ID/name)" if skipped_count > 0
    notes << "#{missing_dob_count} missing DOB" if missing_dob_count > 0
    notes << "#{missing_email_count} blank email" if missing_email_count > 0
    log!("Notes: #{notes.join(', ')}.") if notes.any?

    elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_monotonic).round(2)
    @state["status"] = "completed"
    @state["finished_at"] = Time.zone.now.iso8601
    log!(
      "Import complete in #{elapsed}s — #{@state['upserted_count']} active student(s) synced, " \
      "#{archived_count} archived across #{@state['pages_processed']} page(s)."
    )

    Rails.logger.info(
      "[Blackbaud::StudentImport] Completed: #{@state['upserted_count']} upserted, " \
      "#{archived_count} archived across #{@state['pages_processed']} page(s) in #{elapsed}s"
    )

    {
      upserted_count: @state["upserted_count"],
      archived_count: archived_count,
      pages_processed: @state["pages_processed"],
      skipped_count: skipped_count,
      synced_at: sync_started_at
    }
  rescue StandardError => e
    @state["status"] = "failed"
    @state["finished_at"] = Time.zone.now.iso8601
    @state["error"] = e.message
    log!("ERROR: #{e.message}")
    Rails.logger.error("[Blackbaud::StudentImport] Failed: #{e.class}: #{e.message}")
    raise
  end

  private

  def log!(message)
    @state["logs"] << self.class.format_log_line(message)
    AppSetting.save_blackbaud_import_status!(@state)
  end

  def map_student(raw, timestamp)
    bb_id = raw["id"].to_i
    firstname = raw["first_name"].to_s.squish
    lastname = raw["last_name"].to_s.squish
    return [ nil, {} ] if bb_id <= 0 || firstname.blank? || lastname.blank?

    dob = parse_date(raw["dob"])
    email = raw["email"].to_s.strip

    row = {
      bb_id: bb_id,
      firstname: firstname,
      lastname: lastname,
      dob: dob,
      email: email,
      archived: nil,
      created_at: timestamp,
      updated_at: timestamp
    }

    [ row, { missing_dob: dob.nil?, missing_email: email.empty? } ]
  end

  def parse_date(value)
    return nil if value.blank?

    str = value.to_s.strip
    Date.iso8601(str[0, 10])
  rescue ArgumentError
    begin
      Date.parse(str)
    rescue ArgumentError
      nil
    end
  end
end
