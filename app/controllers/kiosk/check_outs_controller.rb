module Kiosk
  class CheckOutsController < BaseController
    def new
      if kiosk_guest_mode?
        guest_ids = Array(session[:kiosk_guest_visit_ids]).map(&:to_i)
        @active_visits = Visit.on_campus.where(id: guest_ids).includes(:visitor).order(checked_in_at: :desc)
      else
        @active_visits = Visit.on_campus.includes(:visitor).order(checked_in_at: :desc)
      end
    end

    def create
      visit = find_active_visit

      if visit && guest_owns_visit?(visit)
        visit.check_out!(method: "self")
        redirect_to kiosk_root_path, notice: "Goodbye, #{visit.visitor.firstname}! You are signed out."
      else
        redirect_to new_kiosk_check_out_path, alert: "We could not find an active sign-in matching that ID."
      end
    end

    private

    def find_active_visit
      if params[:visit_id].present?
        return Visit.on_campus.find_by(id: params[:visit_id])
      end

      scan = params.fetch(:scan, {}).permit(:firstname, :lastname, :date_of_birth, :license_number, :license_state)
      visitor = User.find_from_scan(
        license_number: scan[:license_number],
        license_state: scan[:license_state],
        firstname: scan[:firstname],
        lastname: scan[:lastname],
        date_of_birth: scan[:date_of_birth].presence
      )
      visitor&.active_visit
    end
  end
end
