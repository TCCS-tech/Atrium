module Admin
  module Visits
    class DenialsController < Admin::BaseController
      def create
        @visit = Visit.find(params[:visit_id])
        @visit.deny!(admin: current_user, note: params[:override_note])

        redirect_back_or_to admin_root_path, status: :see_other, alert: "Check-in denied for #{@visit.visitor.full_name}."
      end
    end
  end
end
