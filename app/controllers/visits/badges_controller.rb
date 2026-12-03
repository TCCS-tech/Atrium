module Visits
  class BadgesController < ApplicationController
    before_action :require_kiosk_access

    def show
      @visit = Visit.includes(:visitor).find(params[:visit_id])
      @print_result = BadgePrinter.print(@visit, badge_url: visit_badge_url(@visit))
    end
  end
end
