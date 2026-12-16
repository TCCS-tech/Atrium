class AppSetting < ApplicationRecord
  SEX_OFFENDER_CHECK_KEY = "sex_offender_check_enabled".freeze
  SEX_OFFENDER_RECHECK_DAYS_KEY = "sex_offender_recheck_days".freeze
  KIOSK_ACCESS_CODE_KEY = "kiosk_access_code".freeze
  SECURITY_ALERT_SMS_KEY = "security_alert_sms_enabled".freeze
  PHOTO_CROPPER_PROMPT_KEY = "photo_cropper_prompt".freeze
  PRINT_MODE_KEY_PREFIX = "badge_print_mode_".freeze
  PRINT_MODES = %w[agent browser disabled].freeze

  BLACKBAUD_AUTH_CODE_KEY = "blackbaud_authorization_code".freeze
  BLACKBAUD_ACCESS_TOKEN_KEY = "blackbaud_access_token".freeze
  BLACKBAUD_REFRESH_TOKEN_KEY = "blackbaud_refresh_token".freeze
  BLACKBAUD_TOKEN_EXPIRES_AT_KEY = "blackbaud_token_expires_at".freeze
  BLACKBAUD_ENVIRONMENT_ID_KEY = "blackbaud_environment_id".freeze
  BLACKBAUD_ENVIRONMENT_NAME_KEY = "blackbaud_environment_name".freeze
  BLACKBAUD_CONNECTED_EMAIL_KEY = "blackbaud_connected_email".freeze
  BLACKBAUD_CONNECTED_AT_KEY = "blackbaud_connected_at".freeze
  BLACKBAUD_IMPORT_STATUS_KEY = "blackbaud_import_status".freeze

  BLACKBAUD_OAUTH_KEYS = [
    BLACKBAUD_AUTH_CODE_KEY,
    BLACKBAUD_ACCESS_TOKEN_KEY,
    BLACKBAUD_REFRESH_TOKEN_KEY,
    BLACKBAUD_TOKEN_EXPIRES_AT_KEY,
    BLACKBAUD_ENVIRONMENT_ID_KEY,
    BLACKBAUD_ENVIRONMENT_NAME_KEY,
    BLACKBAUD_CONNECTED_EMAIL_KEY,
    BLACKBAUD_CONNECTED_AT_KEY
  ].freeze

  MAX_BLACKBAUD_IMPORT_LOG_LINES = 200

  DEFAULT_SEX_OFFENDER_RECHECK_DAYS = 30

  DEFAULT_PHOTO_CROPPER_PROMPT = "Locate the primary portrait headshot (head and shoulders, centered on the person's face) on this ID card. Ignore any small ghost/watermark thumbnail portraits. Return ONLY a JSON object with integer keys ymin, xmin, ymax, xmax on a 0 to 1000 normalized scale.".freeze

  validates :key, presence: true, uniqueness: true

  def self.get(key, default: nil)
    find_by(key: key.to_s)&.value || default
  end

  def self.set!(key, value)
    setting = find_or_initialize_by(key: key.to_s)
    setting.update!(value: value.to_s)
    setting
  end

  def self.sex_offender_check_enabled?
    get(SEX_OFFENDER_CHECK_KEY, default: "true") == "true"
  end

  def self.set_sex_offender_check!(enabled)
    set!(SEX_OFFENDER_CHECK_KEY, ActiveModel::Type::Boolean.new.cast(enabled) ? "true" : "false")
  end

  def self.sex_offender_recheck_days
    raw = get(SEX_OFFENDER_RECHECK_DAYS_KEY)
    return DEFAULT_SEX_OFFENDER_RECHECK_DAYS if raw.blank?

    [ raw.to_i, 0 ].max
  end

  def self.set_sex_offender_recheck_days!(days)
    set!(SEX_OFFENDER_RECHECK_DAYS_KEY, [ days.to_i, 0 ].max.to_s)
  end

  def self.kiosk_access_code
    get(KIOSK_ACCESS_CODE_KEY).to_s.strip.presence
  end

  def self.set_kiosk_access_code!(code)
    set!(KIOSK_ACCESS_CODE_KEY, code.to_s.strip)
  end

  def self.valid_kiosk_access_code?(candidate)
    expected = kiosk_access_code
    provided = candidate.to_s.strip
    return false if expected.blank? || provided.blank?
    return false unless expected.bytesize == provided.bytesize

    ActiveSupport::SecurityUtils.secure_compare(expected, provided)
  end

  def self.security_alert_sms_enabled?
    get(SECURITY_ALERT_SMS_KEY, default: "true") == "true"
  end

  def self.set_security_alert_sms!(enabled)
    set!(SECURITY_ALERT_SMS_KEY, ActiveModel::Type::Boolean.new.cast(enabled) ? "true" : "false")
  end

  def self.photo_cropper_prompt
    get(PHOTO_CROPPER_PROMPT_KEY).to_s.strip.presence || DEFAULT_PHOTO_CROPPER_PROMPT
  end

  def self.set_photo_cropper_prompt!(prompt)
    set!(PHOTO_CROPPER_PROMPT_KEY, prompt.to_s.strip)
  end

  def self.print_mode_for(location)
    loc = PrintJob.normalize_location(location)
    if loc.present?
      stored = get("#{PRINT_MODE_KEY_PREFIX}#{loc}").to_s.strip.downcase
      return stored if PRINT_MODES.include?(stored)
    end

    BadgePrinter.adapter_name
  end

  def self.set_print_mode!(location, mode)
    loc = PrintJob.normalize_location(location)
    normalized_mode = mode.to_s.strip.downcase
    raise ArgumentError, "Invalid location: #{location}" if loc.blank?
    raise ArgumentError, "Invalid print mode: #{mode}" unless PRINT_MODES.include?(normalized_mode)

    set!("#{PRINT_MODE_KEY_PREFIX}#{loc}", normalized_mode)
  end

  def self.print_modes_by_location
    Visit::LOCATIONS.index_with { |loc| print_mode_for(loc) }
  end

  def self.blackbaud_authorization_code
    get(BLACKBAUD_AUTH_CODE_KEY).presence
  end

  def self.blackbaud_access_token
    get(BLACKBAUD_ACCESS_TOKEN_KEY).presence
  end

  def self.blackbaud_refresh_token
    get(BLACKBAUD_REFRESH_TOKEN_KEY).presence
  end

  def self.blackbaud_token_expires_at
    raw = get(BLACKBAUD_TOKEN_EXPIRES_AT_KEY)
    return nil if raw.blank?

    Time.zone.at(raw.to_i)
  end

  def self.blackbaud_connected?
    blackbaud_refresh_token.present?
  end

  def self.blackbaud_connection_info
    expires_at = blackbaud_token_expires_at
    connected_at_raw = get(BLACKBAUD_CONNECTED_AT_KEY)
    connected_at = connected_at_raw.present? ? Time.zone.parse(connected_at_raw) : nil

    {
      connected: blackbaud_connected?,
      environment_id: get(BLACKBAUD_ENVIRONMENT_ID_KEY).presence,
      environment_name: get(BLACKBAUD_ENVIRONMENT_NAME_KEY).presence,
      email: get(BLACKBAUD_CONNECTED_EMAIL_KEY).presence,
      connected_at: connected_at,
      expires_at: expires_at,
      token_expired: expires_at.nil? || Time.zone.now >= expires_at
    }
  rescue ArgumentError
    {
      connected: blackbaud_connected?,
      environment_id: get(BLACKBAUD_ENVIRONMENT_ID_KEY).presence,
      environment_name: get(BLACKBAUD_ENVIRONMENT_NAME_KEY).presence,
      email: get(BLACKBAUD_CONNECTED_EMAIL_KEY).presence,
      connected_at: nil,
      expires_at: expires_at,
      token_expired: expires_at.nil? || Time.zone.now >= expires_at
    }
  end

  def self.save_blackbaud_tokens!(token_data, authorization_code: nil)
    transaction do
      set!(BLACKBAUD_AUTH_CODE_KEY, authorization_code) if authorization_code.present?
      set!(BLACKBAUD_ACCESS_TOKEN_KEY, token_data["access_token"]) if token_data["access_token"].present?
      set!(BLACKBAUD_REFRESH_TOKEN_KEY, token_data["refresh_token"]) if token_data["refresh_token"].present?

      if token_data["expires_in"].present?
        expires_at = Time.now.to_i + token_data["expires_in"].to_i
        set!(BLACKBAUD_TOKEN_EXPIRES_AT_KEY, expires_at.to_s)
      end

      set!(BLACKBAUD_ENVIRONMENT_ID_KEY, token_data["environment_id"]) if token_data["environment_id"].present?
      set!(BLACKBAUD_ENVIRONMENT_NAME_KEY, token_data["environment_name"]) if token_data["environment_name"].present?
      set!(BLACKBAUD_CONNECTED_EMAIL_KEY, token_data["email"]) if token_data["email"].present?
      set!(BLACKBAUD_CONNECTED_AT_KEY, Time.zone.now.iso8601) if authorization_code.present? || get(BLACKBAUD_CONNECTED_AT_KEY).blank?
    end
  end

  def self.clear_blackbaud_tokens!
    where(key: BLACKBAUD_OAUTH_KEYS).delete_all
  end

  def self.blackbaud_import_status
    raw = get(BLACKBAUD_IMPORT_STATUS_KEY)
    parsed = raw.present? ? JSON.parse(raw) : {}
    {
      "status" => "idle",
      "started_at" => nil,
      "finished_at" => nil,
      "updated_at" => nil,
      "pages_processed" => 0,
      "rows_processed" => 0,
      "upserted_count" => 0,
      "relations_upserted_count" => 0,
      "links_upserted_count" => 0,
      "archived_count" => 0,
      "error" => nil,
      "logs" => []
    }.merge(parsed)
  rescue JSON::ParserError
    {
      "status" => "idle",
      "started_at" => nil,
      "finished_at" => nil,
      "updated_at" => nil,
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

  def self.save_blackbaud_import_status!(status_hash)
    payload = status_hash.stringify_keys
    if payload["logs"].is_a?(Array) && payload["logs"].size > MAX_BLACKBAUD_IMPORT_LOG_LINES
      payload["logs"] = payload["logs"].last(MAX_BLACKBAUD_IMPORT_LOG_LINES)
    end
    payload["updated_at"] = Time.zone.now.iso8601
    set!(BLACKBAUD_IMPORT_STATUS_KEY, JSON.generate(payload))
    payload
  end
end
