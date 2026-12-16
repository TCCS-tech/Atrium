module Api
  class PrintJobsController < ApplicationController
    allow_unauthenticated_access
    skip_forgery_protection
    before_action :authenticate_print_agent!

    def claim
      location = PrintJob.normalize_location(params[:location])
      return render json: { error: "Invalid or missing location" }, status: :bad_request if location.blank?

      PrintAgent.record_heartbeat!(
        location: location,
        hostname: params[:hostname],
        printer_name: params[:printer_name],
        platform: params[:platform],
        version: params[:version]
      )

      job = PrintJob.claim_next_for!(location)
      return head :no_content unless job

      pdf_bytes = if job.test_print?
        BadgePdfGenerator.render_test(location: job.location)
      else
        BadgePdfGenerator.render(job.visit)
      end

      title = if job.test_print?
        "Atrium Test Badge (#{job.location.titleize})"
      else
        "Atrium Visitor Badge - #{job.visit.visitor.full_name}"
      end

      render json: {
        id: job.id,
        location: job.location,
        title: title,
        pdf_base64: Base64.strict_encode64(pdf_bytes)
      }
    end

    def complete
      job = PrintJob.find(params[:id])
      status = params[:status].to_s.strip.downcase

      if status == "failed"
        job.mark_failed!(params[:error].presence || "Unknown print error")
      else
        job.mark_printed!
      end

      render json: { id: job.id, status: job.status }
    end

    private

    def authenticate_print_agent!
      expected = ENV["PRINT_AGENT_TOKEN"].to_s.strip
      return if expected.blank?

      provided = request.authorization.to_s.sub(/\ABearer\s+/i, "").strip
      provided = params[:token].to_s.strip if provided.blank?

      unless provided.present? && ActiveSupport::SecurityUtils.secure_compare(provided, expected)
        head :unauthorized
      end
    end
  end
end
