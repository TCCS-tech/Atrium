class Blackbaud::StudentImport
  STALE_RUN_TIMEOUT = 10.minutes
  NO_CONTACT_BLACKLIST_NOTE = "Blackbaud Flagged As No Contact".freeze

  def self.perform!(client: Blackbaud::Client.new, list_id: Blackbaud::STUDENT_RELATIONS_LIST_ID)
    new(client:, list_id:).perform!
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
      "rows_processed" => 0,
      "upserted_count" => 0,
      "relations_upserted_count" => 0,
      "links_upserted_count" => 0,
      "archived_count" => 0,
      "error" => nil,
      "logs" => [ format_log_line("Queued Blackbaud student import...", now) ]
    )
  end

  def self.format_log_line(message, time = Time.zone.now)
    "[#{time.strftime('%H:%M:%S')}] #{message}"
  end

  def initialize(client: Blackbaud::Client.new, list_id: Blackbaud::STUDENT_RELATIONS_LIST_ID)
    @client = client
    @list_id = list_id
    @state = {
      "status" => "running",
      "started_at" => nil,
      "finished_at" => nil,
      "pages_processed" => 0,
      "rows_processed" => 0,
      "upserted_count" => 0,
      "relations_upserted_count" => 0,
      "links_upserted_count" => 0,
      "archived_count" => 0,
      "error" => nil,
      "logs" => []
    }
  end

  def perform!
    now = Time.zone.now
    sync_started_at = now.change(usec: now.usec)
    started_monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    @state["started_at"] = sync_started_at.iso8601

    skipped_count = 0
    missing_grad_year_count = 0
    blacklisted_count = 0

    log!("Starting Blackbaud student & relations import (advanced list #{@list_id})...")

    on_refresh = -> { log!("Refreshing Blackbaud OAuth 2.0 access token...") }

    @client.each_advanced_list_page(list_id: @list_id, on_refresh: on_refresh) do |raw_rows, page, _url|
      @state["pages_processed"] = page
      @state["rows_processed"] += raw_rows.size

      students_by_id = {}
      relations_by_id = {}
      links_by_key = {}
      no_contact_by_name = {}

      raw_rows.each do |raw|
        student_row, stats = map_student(raw, sync_started_at)
        if student_row.nil?
          skipped_count += 1
          next
        end

        missing_grad_year_count += 1 if stats[:missing_grad_year]
        students_by_id[student_row[:bb_id]] = student_row

        relation_row, link_row = map_relation_and_link(raw, student_row[:bb_id], sync_started_at)
        if relation_row
          relations_by_id[relation_row[:bb_id]] = relation_row
          links_by_key[[ link_row[:relation_bb_id], link_row[:student_bb_id] ]] = link_row if link_row

          if parse_boolean(raw["Related_NoContact"])
            name_key = [ relation_row[:firstname].downcase, relation_row[:lastname].downcase ]
            no_contact_by_name[name_key] = relation_row
          end
        end
      end

      student_rows = students_by_id.values
      relation_rows = relations_by_id.values
      link_rows = links_by_key.values
      page_blacklisted = 0

      ActiveRecord::Base.transaction do
        if student_rows.any?
          BlackbaudStudent.upsert_all(
            student_rows,
            unique_by: :bb_id,
            update_only: %i[firstname lastname grad_year archived updated_at],
            record_timestamps: false
          )
        end

        if relation_rows.any?
          BlackbaudRelation.upsert_all(
            relation_rows,
            unique_by: :bb_id,
            update_only: %i[firstname lastname updated_at],
            record_timestamps: false
          )
        end

        if link_rows.any?
          BlackbaudStudentRelation.upsert_all(
            link_rows,
            unique_by: %i[relation_bb_id student_bb_id],
            update_only: %i[relationship no_contact updated_at],
            record_timestamps: false
          )
        end

        page_blacklisted = sync_no_contact_blacklist(no_contact_by_name.values)
      end

      blacklisted_count += page_blacklisted

      @state["upserted_count"] = BlackbaudStudent.active.where("updated_at >= ?", sync_started_at).count
      @state["relations_upserted_count"] = BlackbaudRelation.where("updated_at >= ?", sync_started_at).count
      @state["links_upserted_count"] = BlackbaudStudentRelation.where("updated_at >= ?", sync_started_at).count

      log!(
        "Page #{page}: fetched #{raw_rows.size} row(s) — " \
        "#{student_rows.size} student(s), #{relation_rows.size} relation(s), #{link_rows.size} link(s) " \
        "(totals: #{@state['upserted_count']} students, #{@state['relations_upserted_count']} relations)"
      )
    end

    # Only archive missing records AFTER all pages succeed (prevents partial-import data loss)
    log!("All pages fetched. Archiving student records not present in this import...")
    archived_count = BlackbaudStudent
      .where(archived: nil)
      .where("updated_at < ?", sync_started_at)
      .update_all(archived: sync_started_at, updated_at: sync_started_at)

    removed_links_count = BlackbaudStudentRelation
      .where(student_bb_id: BlackbaudStudent.active.select(:bb_id))
      .where("updated_at < ?", sync_started_at)
      .delete_all

    @state["archived_count"] = archived_count
    @state["links_upserted_count"] = BlackbaudStudentRelation.where("updated_at >= ?", sync_started_at).count
    log!("Archived #{archived_count} missing student record(s).")
    log!("Removed #{removed_links_count} stale student-relation link(s).") if removed_links_count > 0
    log!("Added #{blacklisted_count} no-contact relation(s) to the blocklist.") if blacklisted_count > 0

    notes = []
    notes << "#{skipped_count} skipped (missing required student ID/name)" if skipped_count > 0
    notes << "#{missing_grad_year_count} missing grad year (defaulted to 0)" if missing_grad_year_count > 0
    log!("Notes: #{notes.join(', ')}.") if notes.any?

    elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_monotonic).round(2)
    @state["status"] = "completed"
    @state["finished_at"] = Time.zone.now.iso8601
    log!(
      "Import complete in #{elapsed}s — #{@state['upserted_count']} active student(s), " \
      "#{@state['relations_upserted_count']} relation(s), #{@state['links_upserted_count']} link(s) synced, " \
      "#{archived_count} archived across #{@state['pages_processed']} page(s)."
    )

    Rails.logger.info(
      "[Blackbaud::StudentImport] Completed: #{@state['upserted_count']} students, " \
      "#{@state['relations_upserted_count']} relations, #{@state['links_upserted_count']} links, " \
      "#{archived_count} archived across #{@state['pages_processed']} page(s) in #{elapsed}s"
    )

    {
      upserted_count: @state["upserted_count"],
      relations_upserted_count: @state["relations_upserted_count"],
      links_upserted_count: @state["links_upserted_count"],
      archived_count: archived_count,
      removed_links_count: removed_links_count,
      blacklisted_count: blacklisted_count,
      pages_processed: @state["pages_processed"],
      rows_processed: @state["rows_processed"],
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
    bb_id = raw["Student_UserID"].to_i
    firstname = raw["Student_Firstname"].to_s.squish
    lastname = raw["Student_Lastname"].to_s.squish
    return [ nil, {} ] if bb_id <= 0 || firstname.blank? || lastname.blank?

    grad_year_raw = raw["Student_GradYear"].to_s.strip
    missing_grad_year = grad_year_raw.blank?
    grad_year = missing_grad_year ? 0 : grad_year_raw.to_i

    row = {
      bb_id: bb_id,
      firstname: firstname,
      lastname: lastname,
      grad_year: grad_year,
      archived: nil,
      created_at: timestamp,
      updated_at: timestamp
    }

    [ row, { missing_grad_year: missing_grad_year } ]
  end

  def map_relation_and_link(raw, student_bb_id, timestamp)
    relation_bb_id = raw["Related_UserID"].to_i
    firstname = raw["Related_User_Firstname"].to_s.squish
    lastname = raw["Related_User_Lastname"].to_s.squish
    return [ nil, nil ] if relation_bb_id <= 0 || firstname.blank? || lastname.blank?

    relation_row = {
      bb_id: relation_bb_id,
      firstname: firstname,
      lastname: lastname,
      created_at: timestamp,
      updated_at: timestamp
    }

    relationship = raw["Relationship_Related_User"].to_s.squish
    link_row = if relationship.present?
      {
        student_bb_id: student_bb_id,
        relation_bb_id: relation_bb_id,
        relationship: relationship,
        no_contact: parse_boolean(raw["Related_NoContact"]),
        created_at: timestamp,
        updated_at: timestamp
      }
    end

    [ relation_row, link_row ]
  end

  def sync_no_contact_blacklist(relation_rows)
    added = 0

    relation_rows.each do |relation|
      firstname = relation[:firstname]
      lastname = relation[:lastname]

      already_listed = BlacklistEntry.where(
        "LOWER(firstname) = ? AND LOWER(lastname) = ?",
        firstname.downcase,
        lastname.downcase
      ).exists?
      next if already_listed

      BlacklistEntry.create!(
        firstname: firstname,
        lastname: lastname,
        notes: NO_CONTACT_BLACKLIST_NOTE
      )
      added += 1
    end

    added
  end

  def parse_boolean(value)
    return false if value.nil?

    ActiveModel::Type::Boolean.new.cast(value.to_s.strip.downcase) == true
  end
end
