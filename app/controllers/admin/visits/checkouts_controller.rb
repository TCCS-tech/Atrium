module Admin
  module Visits
    class CheckoutsController < Admin::BaseController
      def create
        @visit = Visit.find(params[:visit_id])
        @visit.check_out!(method: "admin", by: current_user)

        respond_to do |format|
          format.turbo_stream { head :ok }
          format.html { redirect_to admin_root_path, notice: "Signed out #{@visit.visitor.full_name}." }
        end
      end
    end
  end
end
