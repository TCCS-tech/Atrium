module Visits
  class BadgesController < ApplicationController
    allow_unauthenticated_access
    before_action :require_kiosk_access

    def show
      @visit = Visit.includes(:visitor).find(params[:visit_id])
      if kiosk_guest_mode? && !Array(session[:kiosk_guest_visit_ids]).map(&:to_i).include?(@visit.id)
        redirect_to kiosk_root_path and return
      end

      @print_result = BadgePrinter.print(@visit, badge_url: visit_badge_url(@visit))
    end
  end
end
