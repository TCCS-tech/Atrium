module Kiosk
  class CheckInsController < BaseController
    def new
      @visitor_type = kiosk_visitor_type(params[:visitor_type])
    end

    def create
      scan = scan_params
      locked_location = (kiosk_code_session? && session[:kiosk_location].present?) ? session[:kiosk_location] : scan[:location]

      if scan[:phone].present?
        visitor = User.find_by_phone(scan[:phone])
        if visitor
          complete_check_in(visitor, location: locked_location)
        else
          error_message = "No registered visitor found with that phone number. First-time visitors must scan their driver's license to register."
          respond_to do |format|
            format.json { render json: { error: error_message }, status: :unprocessable_entity }
            format.html do
              @visitor_type = kiosk_visitor_type(scan[:visitor_type])
              @manual_phone = scan[:phone].to_s.strip
              @manual_phone_error = error_message
              render :new, status: :unprocessable_entity
            end
          end
        end
        return
      end

      visitor = User.find_from_scan(
        license_number: scan[:license_number],
        license_state: scan[:license_state],
        firstname: scan[:firstname],
        lastname: scan[:lastname],
        date_of_birth: parse_date(scan[:date_of_birth])
      )

      if visitor
        complete_check_in(visitor, location: locked_location)
      else
        session[:pending_scan] = scan.to_h.merge("location" => locked_location)
        redirect_to new_kiosk_registration_path
      end
    end

    private

    def complete_check_in(visitor, location:)
      target_url = if (existing_visit = visitor.active_visit)
        remember_guest_visit(existing_visit)
        kiosk_visit_path(existing_visit, already_signed_in: 1)
      else
        visit = Visit::CheckIn.perform!(visitor, location: location)
        remember_guest_visit(visit)
        kiosk_visit_path(visit)
      end

      respond_to do |format|
        format.json { render json: { redirect_url: target_url } }
        format.html { redirect_to target_url }
      end
    end

    def scan_params
      params.fetch(:scan, {}).permit(:firstname, :lastname, :date_of_birth, :license_number, :license_state, :location, :visitor_type, :phone)
    end

    def parse_date(value)
      return nil if value.blank?

      Date.parse(value.to_s)
    rescue Date::Error
      nil
    end
  end
end
