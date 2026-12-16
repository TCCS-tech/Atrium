module Visits
  class BadgesController < ApplicationController
    allow_unauthenticated_access
    before_action :require_kiosk_access
    before_action :set_visit

    def show
      respond_to do |format|
        format.html do
          @print_result = if BadgePrinter.agent_mode?(@visit.location)
            { mode: :agent, printed: false }
          else
            BadgePrinter.print(@visit, badge_url: visit_badge_url(@visit))
          end
        end
        format.pdf do
          rotate = ActiveModel::Type::Boolean.new.cast(params[:airprint])
          pdf_bytes = BadgePdfGenerator.render(@visit, rotate_for_airprint: rotate)
          @visit.mark_badge_printed! if rotate
          send_data pdf_bytes,
            filename: "visitor-badge-#{@visit.id}.pdf",
            type: "application/pdf",
            disposition: "inline"
        end
      end
    end

    def create
      target_location = params[:location].presence || @visit.location
      result = BadgePrinter.print(@visit, location: target_location, badge_url: visit_badge_url(@visit))

      if result[:printed]
        location_label = (result[:location] || target_location).to_s.titleize
        notice = if result[:mode] == :agent
          "Badge queued for printing at #{location_label}."
        else
          "Badge sent to printer."
        end
        redirect_back_or_to visit_badge_path(@visit), status: :see_other, notice: notice
      else
        redirect_back_or_to visit_badge_path(@visit), status: :see_other, alert: result[:error] || "Could not queue badge print."
      end
    end

    private

    def set_visit
      @visit = Visit.includes(:visitor).find(params[:visit_id])
      if kiosk_guest_mode? && !Array(session[:kiosk_guest_visit_ids]).map(&:to_i).include?(@visit.id)
        redirect_to kiosk_root_path and return
      end
    end
  end
end
