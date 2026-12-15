module Kiosk
  class LicenseFrameChecksController < BaseController
    MAX_FRAME_BYTES = 2.megabytes

    # Concurrent requests must never overwrite kiosk session or flash cookies.
    before_action { request.session_options[:skip] = true }
    rate_limit to: 15, within: 10.seconds, name: :burst, by: -> { session.id&.private_id || request.remote_ip },
      with: -> { render json: { ready: false, disabled: true, error: "rate_limited" }, status: :too_many_requests }
    rate_limit to: 25, within: 1.minute, name: :per_minute, by: -> { session.id&.private_id || request.remote_ip },
      with: -> { render json: { ready: false, disabled: true, error: "rate_limited" }, status: :too_many_requests }
    rate_limit to: 100, within: 1.hour, name: :per_hour, by: -> { session.id&.private_id || request.remote_ip },
      with: -> { render json: { ready: false, disabled: true, error: "rate_limited" }, status: :too_many_requests }

    def create
      unless LicenseFrameEvaluator.configured?
        render json: { ready: false, disabled: true, hint: nil, message: nil, scores: {}, duration_ms: 0, error: nil }
        return
      end

      frame = params[:frame]
      unless valid_frame?(frame)
        render json: { ready: false, error: "invalid_frame" }, status: :unprocessable_entity
        return
      end

      result = LicenseFrameEvaluator.evaluate(
        image_bytes: frame.read,
        content_type: frame.content_type
      )

      render json: result
    end

    private

    def valid_frame?(frame)
      frame.respond_to?(:read) &&
        frame.respond_to?(:content_type) &&
        frame.content_type.to_s.start_with?("image/") &&
        frame.size.to_i.positive? &&
        frame.size.to_i <= MAX_FRAME_BYTES
    end
  end
end
