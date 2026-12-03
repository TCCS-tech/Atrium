module Admin
  module Visits
    class OverridesController < Admin::BaseController
      def create
        @visit = Visit.find(params[:visit_id])
        @visit.override_and_allow!(admin: current_user, note: params[:override_note])

        respond_to do |format|
          format.turbo_stream { head :ok }
          format.html { redirect_to admin_root_path, notice: "Alert overridden. #{@visit.visitor.full_name} is now checked in." }
        end
      end
    end
  end
end
