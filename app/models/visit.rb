class Visit < ApplicationRecord
  STATUSES = %w[pending_review checked_in checked_out denied].freeze
  CHECKOUT_METHODS = %w[self admin auto].freeze
  LOCATIONS = %w[elementary secondary gate].freeze
  AUTO_CHECKOUT_MINUTES = [ 15, 30, 60 ].freeze

  enum :status, STATUSES.index_by(&:itself), default: "checked_in"

  SECURITY_ALERT_TTL = 24.hours

  belongs_to :visitor, class_name: "User", inverse_of: :visits
  belongs_to :checked_out_by, class_name: "User", optional: true
  belongs_to :overridden_by, class_name: "User", optional: true

  validates :checkout_method, inclusion: { in: CHECKOUT_METHODS }, allow_blank: true
  validates :location, inclusion: { in: LOCATIONS }, allow_blank: true

  scope :on_campus, -> { where(status: "checked_in") }
  scope :pending_alerts, -> { where(status: "pending_review") }
  scope :today, -> { where(visits: { created_at: Time.zone.now.all_day }) }
  scope :recent, -> { order(Arel.sql("COALESCE(visits.checked_in_at, visits.created_at) DESC")) }

  after_create_commit :broadcast_admin_create
  after_update_commit :broadcast_admin_update
  after_update_commit :broadcast_kiosk_update

  def flagged?
    alert_reason.present?
  end

  def alert_reason_label
    case alert_reason
    when "blacklist" then "Blocklist"
    when "sex_offender" then "Sex offender"
    when "both" then "Blocklist & Sex offender"
    else alert_reason.to_s.humanize
    end
  end

  def overridden?
    overridden_at.present?
  end

  def check_out!(method:, by: nil)
    update!(
      status: "checked_out",
      checked_out_at: Time.zone.now,
      checkout_method: method.to_s,
      checked_out_by: by
    )
  end

  def override_and_allow!(admin:, note: nil)
    update!(
      status: "checked_in",
      checked_in_at: Time.zone.now,
      overridden_by: admin,
      overridden_at: Time.zone.now,
      override_note: note.presence
    )
  end

  def deny!(admin:, note: nil)
    update!(
      status: "denied",
      overridden_by: admin,
      overridden_at: Time.zone.now,
      override_note: note.presence
    )
  end

  def mark_badge_printed!
    update!(badge_printed_at: Time.zone.now)
  end

  def schedule_auto_checkout!(minutes)
    mins = minutes.to_i
    raise ArgumentError, "Invalid auto checkout duration: #{minutes}" unless AUTO_CHECKOUT_MINUTES.include?(mins)

    target_time = mins.minutes.from_now.change(usec: 0)
    update!(auto_checkout_at: target_time)
    ScheduledAutoCheckoutJob.set(wait_until: target_time).perform_later(id, target_time.to_i)
    target_time
  end

  def cancel_auto_checkout!
    update!(auto_checkout_at: nil)
  end

  def ensure_security_alert_token!
    return security_alert_token if security_alert_token.present?

    token = SecureRandom.base58(12)
    update_column(:security_alert_token, token)
    token
  end

  def self.find_by_valid_security_alert_token(token)
    return nil if token.blank?

    visit = find_by(security_alert_token: token.to_s.strip)
    return nil unless visit && visit.created_at >= SECURITY_ALERT_TTL.ago

    visit
  end

  private

  def broadcast_admin_create
    broadcast_prepend_to(
      "admin_visits",
      target: "admin_visits_list",
      partial: "admin/visits/visit_row",
      locals: { visit: self }
    )

    if pending_review?
      broadcast_prepend_to(
        "admin_visits",
        target: "admin_pending_alerts",
        partial: "admin/visits/alert_card",
        locals: { visit: self }
      )
    end
  end

  def broadcast_admin_update
    broadcast_replace_to(
      "admin_visits",
      target: ActionView::RecordIdentifier.dom_id(self, :admin_row),
      partial: "admin/visits/visit_row",
      locals: { visit: self }
    )

    unless pending_review?
      broadcast_remove_to(
        "admin_visits",
        target: ActionView::RecordIdentifier.dom_id(self, :alert_card)
      )
    end
  end

  def broadcast_kiosk_update
    broadcast_replace_to(
      "kiosk_visit_#{id}",
      target: "kiosk_visit_status",
      partial: "kiosk/visits/status",
      locals: { visit: self }
    )
  end
end
