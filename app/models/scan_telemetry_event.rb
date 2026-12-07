class ScanTelemetryEvent < ApplicationRecord
  RETENTION_PERIOD = 30.days
  OUTCOMES = %w[success photo_success photo_no_barcode error abandoned].freeze
  SOURCES = %w[live_camera photo_upload].freeze

  validates :outcome, inclusion: { in: OUTCOMES }
  validates :source, inclusion: { in: SOURCES }

  scope :recent, -> { order(created_at: :desc) }
  scope :successful, -> { where(outcome: %w[success photo_success]) }

  def self.prune_expired!
    where("created_at < ?", RETENTION_PERIOD.ago).delete_all
  end

  def self.summarize_device(ua)
    str = ua.to_s
    return "Unknown" if str.blank?

    device = if str.include?("iPhone")
      "iPhone"
    elsif str.include?("iPad")
      "iPad"
    elsif str.include?("Android")
      "Android"
    elsif str.include?("Macintosh")
      "Mac"
    elsif str.include?("Windows")
      "Windows"
    else
      "Other"
    end

    browser = if str.include?("CriOS") || (str.include?("Chrome") && !str.include?("Edg"))
      "Chrome"
    elsif str.include?("Edg")
      "Edge"
    elsif str.include?("Firefox") || str.include?("FxiOS")
      "Firefox"
    elsif str.include?("Safari")
      "Safari"
    else
      "Browser"
    end

    os_version = str[/OS (\d+[_.\d]*)/, 1]&.tr("_", ".") || str[/Android (\d+[.\d]*)/, 1]
    os_part = os_version ? " #{os_version}" : ""

    "#{device}#{os_part} · #{browser}"
  end
end
