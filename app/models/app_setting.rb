class AppSetting < ApplicationRecord
  SEX_OFFENDER_CHECK_KEY = "sex_offender_check_enabled".freeze
  KIOSK_ACCESS_CODE_KEY = "kiosk_access_code".freeze
  SECURITY_ALERT_SMS_KEY = "security_alert_sms_enabled".freeze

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
end
