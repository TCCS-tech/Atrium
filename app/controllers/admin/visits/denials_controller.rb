module Admin
  module Visits
    class DenialsController < Admin::BaseController
      def create
        @visit = Visit.find(params[:visit_id])
        @visit.deny!(admin: current_user, note: params[:override_note])

        respond_to do |format|
          format.turbo_stream { head :ok }
          format.html { redirect_to admin_root_path, alert: "Check-in denied for #{@visit.visitor.full_name}." }
        end
      end
    end
  end
end
