class PrintAgent < ApplicationRecord
  ONLINE_WINDOW = 90.seconds

  validates :location, presence: true, inclusion: { in: Visit::LOCATIONS }, uniqueness: true
  validates :last_seen_at, presence: true

  def self.record_heartbeat!(location:, hostname: nil, printer_name: nil, platform: nil, version: nil)
    target_location = PrintJob.normalize_location(location)
    return nil if target_location.blank?

    now = Time.zone.now
    attrs = {
      location: target_location,
      last_seen_at: now,
      created_at: now,
      updated_at: now
    }
    attrs[:hostname] = hostname.to_s.strip.presence if hostname.present?
    attrs[:printer_name] = printer_name.to_s.strip.presence if printer_name.present?
    attrs[:platform] = platform.to_s.strip.presence if platform.present?
    attrs[:version] = version.to_s.strip.presence if version.present?

    update_cols = [ :last_seen_at, :updated_at ]
    update_cols << :hostname if attrs.key?(:hostname)
    update_cols << :printer_name if attrs.key?(:printer_name)
    update_cols << :platform if attrs.key?(:platform)
    update_cols << :version if attrs.key?(:version)

    upsert(attrs, unique_by: :location, update_only: update_cols)
    find_by(location: target_location)
  end

  def self.status_by_location
    agents = all.index_by(&:location)
    Visit::LOCATIONS.index_with { |loc| agents[loc] }
  end

  def online?
    last_seen_at.present? && last_seen_at >= ONLINE_WINDOW.ago
  end
end
