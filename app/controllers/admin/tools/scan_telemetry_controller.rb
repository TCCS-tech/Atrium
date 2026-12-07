module Admin
  module Tools
    class ScanTelemetryController < Admin::BaseController
      def index
        @outcome = params[:outcome].presence
        scope = ScanTelemetryEvent.recent
        scope = scope.where(outcome: @outcome) if @outcome.present? && ScanTelemetryEvent::OUTCOMES.include?(@outcome)

        all_events = ScanTelemetryEvent.all
        @total_count = all_events.count
        @success_count = all_events.successful.count
        @success_rate = @total_count.positive? ? ((@success_count.to_f / @total_count) * 100).round(1) : 0
        @avg_duration_ms = all_events.successful.where.not(duration_ms: nil).average(:duration_ms)&.round
        @avg_decode_ms = all_events.where.not(avg_decode_ms: nil).average(:avg_decode_ms)&.round

        @events = paginate(scope, per_page: 100)
      end

      def destroy_all
        count = ScanTelemetryEvent.delete_all
        redirect_to admin_tools_scan_telemetry_index_path, notice: "Deleted #{count} scan telemetry record(s)."
      end
    end
  end
end
