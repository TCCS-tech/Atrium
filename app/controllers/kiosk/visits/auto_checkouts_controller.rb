module Kiosk
  module Visits
    class AutoCheckoutsController < Kiosk::BaseController
      before_action :set_visit

      def update
        minutes = params[:minutes].to_i

        if Visit::AUTO_CHECKOUT_MINUTES.include?(minutes) && @visit.checked_in?
          @visit.schedule_auto_checkout!(minutes)
        end

        redirect_to kiosk_visit_path(@visit)
      end

      def destroy
        @visit.cancel_auto_checkout! if @visit.checked_in?
        redirect_to kiosk_visit_path(@visit)
      end

      private

      def set_visit
        @visit = Visit.find(params[:visit_id])
        return if guest_owns_visit?(@visit)

        redirect_to kiosk_root_path
      end
    end
  end
end
