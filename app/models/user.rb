require "openssl"

class User < ApplicationRecord
  USER_TYPES = %w[employee vendor guardian].freeze
  KIOSK_VISITOR_TYPES = %w[guardian vendor].freeze
  ROLES = %w[visitor user admin].freeze

  enum :user_type, USER_TYPES.index_by(&:itself), default: "guardian"
  enum :role, ROLES.index_by(&:itself), default: "visitor"

  has_many :visits, foreign_key: :visitor_id, inverse_of: :visitor, dependent: :destroy
  has_many :checked_out_visits, class_name: "Visit", foreign_key: :checked_out_by_id, inverse_of: :checked_out_by, dependent: :nullify
  has_many :overridden_visits, class_name: "Visit", foreign_key: :overridden_by_id, inverse_of: :overridden_by, dependent: :nullify
  has_many :created_blacklist_entries, class_name: "BlacklistEntry", foreign_key: :created_by_id, inverse_of: :created_by, dependent: :nullify
  has_many :created_security_contacts, class_name: "SecurityContact", foreign_key: :created_by_id, inverse_of: :created_by, dependent: :nullify
  has_many :sms_broadcasts, foreign_key: :sender_id, inverse_of: :sender, dependent: :destroy
  has_one_attached :license_front_image
  has_one_attached :badge_photo

  normalizes :firstname, :lastname, :company, with: ->(v) { v.to_s.squish }
  normalizes :email, with: ->(v) { v.to_s.strip.downcase.presence }
  normalizes :phone, with: ->(v) { normalize_phone(v) }
  normalizes :license_state, with: ->(v) { v.to_s.strip.upcase.presence }

  validates :firstname, :lastname, presence: true
  validates :phone, :date_of_birth, presence: true, on: :kiosk_registration
  validates :phone, uniqueness: true, allow_blank: true
  validates :email, uniqueness: { case_sensitive: false }, allow_blank: true
  validates :google_uid, uniqueness: true, allow_blank: true

  after_commit :broadcast_admin_refresh, on: %i[create update destroy]

  scope :visitors, -> { where(role: %w[visitor user admin]) }
  scope :staff_accounts, -> { where(role: %w[user admin]) }
  scope :on_campus, -> { joins(:visits).merge(Visit.on_campus).distinct }
  scope :visited_on, ->(date) {
    range = date.in_time_zone.all_day
    joins(:visits)
      .where("COALESCE(visits.checked_in_at, visits.created_at) BETWEEN ? AND ?", range.begin, range.end)
      .distinct
  }
  scope :with_phone, -> { where.not(phone: [ nil, "" ]) }
  scope :search, ->(query) {
    return all if query.blank?

    term = "%#{sanitize_sql_like(query.to_s.strip)}%"
    where(
      "users.firstname ILIKE :q OR users.lastname ILIKE :q OR (users.firstname || ' ' || users.lastname) ILIKE :q OR users.email ILIKE :q OR users.phone ILIKE :q OR users.company ILIKE :q",
      q: term
    )
  }

  def self.normalize_phone(raw)
    digits = raw.to_s.gsub(/\D/, "")
    return nil if digits.blank?
    return "+1#{digits}" if digits.length == 10
    return "+#{digits}" if digits.length == 11 && digits.start_with?("1")

    "+#{digits}"
  end

  def self.digest_license(license_number:, state: nil)
    return nil if license_number.blank?

    payload = "#{state.to_s.strip.upcase}:#{license_number.to_s.strip.upcase.gsub(/[^A-Z0-9]/, '')}"
    OpenSSL::HMAC.hexdigest("SHA256", Rails.application.secret_key_base, payload)
  end

  def self.find_from_scan(license_number: nil, license_state: nil, firstname: nil, lastname: nil, date_of_birth: nil)
    if license_number.present?
      digest = digest_license(license_number:, state: license_state)
      found = find_by(license_number_digest: digest)
      return found if found
    end

    if firstname.present? && lastname.present? && date_of_birth.present?
      where("LOWER(firstname) = ? AND LOWER(lastname) = ?", firstname.to_s.squish.downcase, lastname.to_s.squish.downcase)
        .find_by(date_of_birth:)
    end
  end

  def self.find_by_phone(raw_phone)
    normalized = normalize_phone(raw_phone)
    return nil if normalized.blank?

    find_by(phone: normalized)
  end

  def self.from_google_omniauth(auth)
    email = auth.dig("info", "email").to_s.strip.downcase
    allowed_domain = ENV.fetch("ALLOWED_GOOGLE_DOMAIN", "tccs.org").strip.downcase
    if allowed_domain.present? && !email.end_with?("@#{allowed_domain}")
      return nil
    end

    uid = auth["uid"].to_s
    user = find_by(google_uid: uid) || find_by("LOWER(email) = ?", email)

    if user
      user.google_uid ||= uid
      user.save!
      user
    else
      create!(
        google_uid: uid,
        email: email,
        firstname: auth.dig("info", "first_name").presence || email.split("@").first.titleize,
        lastname: auth.dig("info", "last_name").presence || "Staff",
        user_type: "employee",
        role: "visitor"
      )
    end
  end

  def full_name
    "#{firstname} #{lastname}".strip
  end

  def assign_license!(license_number:, state: nil)
    return if license_number.blank?

    self.license_state = state
    self.license_number_digest = self.class.digest_license(license_number:, state:)
  end

  def active_visit
    visits.on_campus.order(checked_in_at: :desc).first
  end

  def on_campus?
    visits.on_campus.exists?
  end

  def can_access_kiosk?
    user? || admin?
  end

  def can_access_admin?
    admin?
  end

  private

  def broadcast_admin_refresh
    broadcast_refresh_to("admin_visits")
  end
end
