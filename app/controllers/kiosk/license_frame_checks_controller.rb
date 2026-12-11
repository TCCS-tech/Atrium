module Kiosk
  class LicenseFrameChecksController < BaseController
    MAX_FRAME_BYTES = 2.megabytes

    def create
      # Never emit Set-Cookie on concurrent polling requests (prevents clobbering session/flash)
      request.session_options[:skip] = true

      unless LicenseFrameEvaluator.available?
        render json: { ready: false, disabled: true, hint: nil, message: nil, scores: {}, duration_ms: 0, error: nil }
        return
      end

      frame = params[:frame]
      unless valid_frame?(frame)
        render json: { ready: false, error: "Invalid image frame" }, status: :unprocessable_entity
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
