module Kiosk
  class ScanTelemetryController < BaseController
    def create
      attrs = telemetry_params.to_h
      attrs["user_agent"] = request.user_agent.to_s.truncate(500)
      attrs["device_summary"] = ScanTelemetryEvent.summarize_device(request.user_agent)
      attrs["location"] ||= session[:kiosk_location]

      ScanTelemetryEvent.create!(attrs)
      # Never emit Set-Cookie on concurrent telemetry beacons (prevents wiping flash/session from check_in/check_out)
      request.session_options[:skip] = true
      head :created
    rescue ActiveRecord::RecordInvalid
      request.session_options[:skip] = true
      head :unprocessable_entity
    end

    private

    def telemetry_params
      params.permit(
        :outcome, :source, :location,
        :duration_ms, :camera_ready_ms, :wasm_load_ms,
        :frames_tried, :avg_decode_ms, :last_sharpness,
        :video_resolution, :camera_label, :decoder_mode, :error_message,
        metadata: {}
      )
    end
  end
end
