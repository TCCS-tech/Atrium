class PrintJob < ApplicationRecord
  STATUSES = %w[pending claimed printed failed expired].freeze
  STALE_AFTER = 5.minutes
  MAX_HISTORY = 100

  enum :status, STATUSES.index_by(&:itself), default: "pending"

  belongs_to :visit, optional: true

  validates :location, presence: true, inclusion: { in: Visit::LOCATIONS }

  scope :for_location, ->(loc) { where(location: normalize_location(loc)) }
  scope :fresh, -> { where("created_at >= ?", STALE_AFTER.ago) }
  scope :recent, -> { order(created_at: :desc, id: :desc) }

  after_create_commit :notify_agents

  def self.normalize_location(loc)
    normalized = loc.to_s.strip.downcase.presence
    Visit::LOCATIONS.include?(normalized) ? normalized : nil
  end

  def self.enqueue_for_visit!(visit, location: nil)
    target_location = normalize_location(location.presence || visit.location)
    return nil if target_location.blank?

    create!(visit: visit, location: target_location, status: "pending")
  end

  def self.enqueue_test!(location:)
    target_location = normalize_location(location)
    raise ArgumentError, "Invalid location: #{location}" if target_location.blank?

    create!(visit: nil, location: target_location, status: "pending")
  end

  def self.claim_next_for!(location)
    target_location = normalize_location(location)
    return nil if target_location.blank?

    transaction do
      cutoff = STALE_AFTER.ago
      where(location: target_location, status: "pending")
        .where("created_at < ?", cutoff)
        .update_all(status: "expired", updated_at: Time.zone.now)

      job = where(location: target_location, status: "pending")
        .where("created_at >= ?", cutoff)
        .order(:created_at, :id)
        .lock("FOR UPDATE SKIP LOCKED")
        .first
      return nil unless job

      job.update!(status: "claimed", claimed_at: Time.zone.now)
      job
    end
  end

  def self.prune!(keep: MAX_HISTORY)
    keep_ids = order(created_at: :desc, id: :desc).limit(keep).pluck(:id)
    return 0 if keep_ids.size < keep

    where.not(status: %w[pending claimed]).where.not(id: keep_ids).delete_all
  end

  def mark_printed!
    update!(status: "printed", printed_at: Time.zone.now, error_message: nil)
    visit&.mark_badge_printed!
  end

  def mark_failed!(message)
    update!(status: "failed", error_message: message.to_s.truncate(1000))
  end

  def test_print?
    visit_id.nil?
  end

  private

  def notify_agents
    PrintJobNotifier.notify(location: location, job_id: id)
    self.class.prune!
  end
end
