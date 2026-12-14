module Admin
  class DashboardController < BaseController
    def show
      @visits_version = "#{Visit.count}:#{Visit.maximum(:updated_at)&.to_f}"

      if request.format.json?
        render json: { version: @visits_version }
        return
      end

      @filter = params[:filter].presence || "on_campus"
      @query = params[:q].to_s.strip
      @user_type = params[:user_type].presence
      @location = params[:location].presence
      @date = parse_date(params[:date])

      @pending_alerts = Visit.pending_alerts.includes(:visitor).recent
      @on_campus_count = Visit.on_campus.count
      @on_campus_sms_ready_count = User.on_campus.with_phone.count
      @today_total_count = Visit.today.count

      scope = Visit.includes(:visitor, :checked_out_by, :overridden_by).recent
      scope = case @filter
      when "on_campus" then scope.on_campus
      when "alerts", "pending" then scope.alerts
      when "all" then @date.present? ? scope.on_date(@date) : scope
      else @date.present? ? scope.on_date(@date) : scope.today
      end

      if @query.present?
        scope = scope.joins(:visitor).merge(User.search(@query))
      end

      if @user_type.present? && User::USER_TYPES.include?(@user_type)
        scope = scope.joins(:visitor).where(users: { user_type: @user_type })
      end

      if @location.present? && Visit::LOCATIONS.include?(@location)
        scope = scope.where(location: @location)
      end

      @visits = paginate(scope, per_page: 100)
    end

    private

    def parse_date(value)
      return nil if value.blank?

      Date.iso8601(value.to_s.strip)
    rescue Date::Error
      nil
    end
  end
end
