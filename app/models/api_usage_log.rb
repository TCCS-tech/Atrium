class ApiUsageLog < ApplicationRecord
  OFFENDERS_FREE_MONTHLY_LIMIT = 50
  OFFENDERS_OVERAGE_RATE = 0.20

  validates :provider, presence: true

  scope :for_provider, ->(name) { where(provider: name) }
  scope :this_month, -> { where(created_at: Time.zone.now.all_month) }

  def self.record!(provider:, endpoint: nil)
    create!(provider: provider.to_s, endpoint: endpoint)
  rescue StandardError => e
    Rails.logger.warn("[ApiUsageLog] Failed to record usage: #{e.message}")
  end

  def self.monthly_offenders_summary
    count = for_provider("offenders_io").this_month.count
    billable = [ count - OFFENDERS_FREE_MONTHLY_LIMIT, 0 ].max

    {
      month_label: Time.zone.now.strftime("%B %Y"),
      count: count,
      free_limit: OFFENDERS_FREE_MONTHLY_LIMIT,
      remaining_free: [ OFFENDERS_FREE_MONTHLY_LIMIT - count, 0 ].max,
      billable_calls: billable,
      estimated_cost: billable * OFFENDERS_OVERAGE_RATE
    }
  end
end
