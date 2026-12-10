module Kiosk
  class CheckInsController < BaseController
    def new
      @visitor_type = kiosk_visitor_type(params[:visitor_type])
    end

    def create
      scan = scan_params
      locked_location = (kiosk_code_session? && session[:kiosk_location].present?) ? session[:kiosk_location] : scan[:location]

      visitor = User.find_from_scan(
        license_number: scan[:license_number],
        license_state: scan[:license_state],
        firstname: scan[:firstname],
        lastname: scan[:lastname],
        date_of_birth: parse_date(scan[:date_of_birth])
      )

      if visitor
        if (existing_visit = visitor.active_visit)
          remember_guest_visit(existing_visit)
          redirect_to kiosk_visit_path(existing_visit, already_signed_in: 1)
        else
          visit = Visit::CheckIn.perform!(visitor, location: locked_location)
          remember_guest_visit(visit)
          redirect_to kiosk_visit_path(visit)
        end
      else
        session[:pending_scan] = scan.to_h.merge("location" => locked_location)
        redirect_to new_kiosk_registration_path
      end
    end

    private

    def scan_params
      params.fetch(:scan, {}).permit(:firstname, :lastname, :date_of_birth, :license_number, :license_state, :location, :visitor_type)
    end

    def parse_date(value)
      return nil if value.blank?

      Date.parse(value.to_s)
    rescue Date::Error
      nil
    end
  end
end
