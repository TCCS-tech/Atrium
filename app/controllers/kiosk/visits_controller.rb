module Kiosk
  class VisitsController < BaseController
    def show
      @visit = Visit.includes(:visitor).find(params[:id])
    end
  end
end
