module Kiosk
  class VisitsController < BaseController
    def show
      @visit = Visit.includes(:visitor).find(params[:id])
      unless guest_owns_visit?(@visit)
        respond_to do |format|
          format.html { redirect_to kiosk_root_path }
          format.json { head :forbidden }
        end
        return
      end

      respond_to do |format|
        format.html
        format.json { render json: { id: @visit.id, status: @visit.status } }
      end
    end
  end
end
