class AppSetting < ApplicationRecord
  SEX_OFFENDER_CHECK_KEY = "sex_offender_check_enabled".freeze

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
end
