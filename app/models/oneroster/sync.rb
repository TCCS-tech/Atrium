class Oneroster::Sync
  def self.perform!(client: Oneroster::Client.new, page_size: 100)
    new(client:, page_size:).perform!
  end

  def initialize(client: Oneroster::Client.new, page_size: 100)
    @client = client
    @page_size = page_size
  end

  def perform!
    sync_started_at = Time.zone.now
    upserted_count = 0
    pages_processed = 0

    @client.each_user_page(limit: @page_size) do |users, page, _total|
      pages_processed = page
      rows = users.filter_map { |u| map_user(u, sync_started_at) }
      next if rows.empty?

      OnerosterUser.upsert_all(
        rows,
        unique_by: :source_id,
        update_only: %i[role firstname lastname phone status date_last_modified agents archived]
      )
      upserted_count += rows.size
    end

    # Only archive missing records AFTER all pages succeed (prevents partial-sync data loss)
    archived_count = OnerosterUser
      .where(archived: nil)
      .where("updated_at < ?", sync_started_at)
      .update_all(archived: sync_started_at, updated_at: sync_started_at)

    Rails.logger.info(
      "[Oneroster::Sync] Completed: #{upserted_count} upserted, #{archived_count} archived across #{pages_processed} page(s)"
    )

    {
      upserted_count: upserted_count,
      archived_count: archived_count,
      pages_processed: pages_processed,
      synced_at: sync_started_at
    }
  end

  private

  def map_user(raw, timestamp)
    source_id = raw["sourcedId"].to_s.strip
    return nil if source_id.blank?

    agents = Array(raw["agents"]).filter_map { |a| a["sourcedId"].to_s.strip.presence }

    {
      source_id: source_id,
      role: raw["role"].to_s.strip.downcase.presence,
      firstname: raw["givenName"].to_s.squish.presence,
      lastname: raw["familyName"].to_s.squish.presence,
      phone: User.normalize_phone(raw["phone"]),
      status: raw["status"].to_s.strip.downcase.presence,
      date_last_modified: parse_timestamp(raw["dateLastModified"]),
      agents: agents,
      archived: nil,
      created_at: timestamp,
      updated_at: timestamp
    }
  end

  def parse_timestamp(value)
    return nil if value.blank?

    Time.zone.parse(value.to_s)
  rescue ArgumentError
    nil
  end
end
