module Kiosk
  class VisitsController < BaseController
    def show
      @visit = Visit.includes(:visitor).find(params[:id])
      redirect_to kiosk_root_path unless guest_owns_visit?(@visit)
    end
  end
end
