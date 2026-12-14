module Admin
  module Visits
    class CheckoutsController < Admin::BaseController
      def create
        @visit = Visit.find(params[:visit_id])
        @visit.check_out!(method: "admin", by: current_user)

        redirect_back_or_to admin_root_path, status: :see_other, notice: "Signed out #{@visit.visitor.full_name}."
      end
    end
  end
end
