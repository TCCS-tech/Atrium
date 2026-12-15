# Enforces server-side rolling safety caps on all outbound Gemini API calls
# (live frame evaluation and portrait cropping) backed by ApiUsageLog.
class GeminiBudget
  PROVIDER = "gemini".freeze
  LOCK_KEY = 2_026_121_401

  DEFAULT_MAX_PER_MINUTE = 30
  DEFAULT_MAX_PER_HOUR = 300
  DEFAULT_MAX_PER_DAY = 1_000

  Result = Data.define(:allowed, :window, :count, :limit) do
    def allowed?
      allowed
    end

    def depleted?
      !allowed
    end
  end

  def self.limits
    {
      minute: parse_limit("GEMINI_MAX_CALLS_PER_MINUTE", DEFAULT_MAX_PER_MINUTE),
      hour: parse_limit("GEMINI_MAX_CALLS_PER_HOUR", DEFAULT_MAX_PER_HOUR),
      day: parse_limit("GEMINI_MAX_CALLS_PER_DAY", DEFAULT_MAX_PER_DAY)
    }
  end

  def self.reserve!(endpoint:)
    current_limits = limits

    ApiUsageLog.transaction do
      acquire_lock!
      counts = usage_counts

      if (breached = breached_window(counts, current_limits))
        return Result.new(
          allowed: false,
          window: breached,
          count: counts.fetch(breached),
          limit: current_limits.fetch(breached)
        )
      end

      ApiUsageLog.create!(provider: PROVIDER, endpoint: endpoint.to_s)
      Result.new(allowed: true, window: nil, count: counts[:day] + 1, limit: current_limits[:day])
    end
  rescue StandardError => e
    Rails.logger.error("[GeminiBudget] Failed to verify quota, blocking Gemini call: #{e.class} #{e.message}")
    Result.new(allowed: false, window: :error, count: 0, limit: 0)
  end

  def self.daily_depleted?
    current_limits = limits
    return true if current_limits[:day] <= 0

    usage_counts[:day] >= current_limits[:day]
  rescue StandardError => e
    Rails.logger.error("[GeminiBudget] Failed to check daily quota: #{e.class} #{e.message}")
    true
  end

  def self.summary
    current_limits = limits
    counts = usage_counts
    today_by_endpoint = ApiUsageLog
      .for_provider(PROVIDER)
      .where(created_at: Time.zone.now.beginning_of_day..)
      .group(:endpoint)
      .count

    breached = breached_window(counts, current_limits)

    {
      minute: { count: counts[:minute], limit: current_limits[:minute] },
      hour: { count: counts[:hour], limit: current_limits[:hour] },
      day: { count: counts[:day], limit: current_limits[:day] },
      decisions_today: today_by_endpoint["decisions"].to_i,
      cropper_today: today_by_endpoint["generate_content"].to_i,
      depleted: breached.present?,
      depleted_window: breached
    }
  end

  def self.usage_counts
    now = Time.zone.now
    minute_ago = now - 1.minute
    hour_ago = now - 1.hour
    day_start = now.beginning_of_day
    since = [ hour_ago, day_start ].min

    sql = ActiveRecord::Base.sanitize_sql_array([
      "COUNT(*) FILTER (WHERE created_at >= ?), COUNT(*) FILTER (WHERE created_at >= ?), COUNT(*) FILTER (WHERE created_at >= ?)",
      minute_ago, hour_ago, day_start
    ])

    minute_count, hour_count, day_count = ApiUsageLog
      .for_provider(PROVIDER)
      .where(created_at: since..)
      .pick(Arel.sql(sql))

    {
      minute: minute_count.to_i,
      hour: hour_count.to_i,
      day: day_count.to_i
    }
  end
  private_class_method :usage_counts

  def self.breached_window(counts, current_limits)
    %i[day hour minute].find { |window| counts.fetch(window) >= current_limits.fetch(window) }
  end
  private_class_method :breached_window

  def self.acquire_lock!
    ApiUsageLog.connection.execute("SELECT pg_advisory_xact_lock(#{LOCK_KEY})")
  end
  private_class_method :acquire_lock!

  def self.parse_limit(env_key, default)
    raw = ENV[env_key].to_s.strip
    return default if raw.blank?
    return default unless /\A\d+\z/.match?(raw)

    raw.to_i
  end
  private_class_method :parse_limit
end
