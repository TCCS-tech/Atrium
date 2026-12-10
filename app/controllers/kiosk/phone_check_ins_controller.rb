module Kiosk
  class PhoneCheckInsController < BaseController
    def new
      @visitor_type = kiosk_visitor_type(params[:visitor_type])
    end

    def create
      @visitor_type = kiosk_visitor_type(check_in_params[:visitor_type])
      @phone = check_in_params[:phone].to_s.strip
      locked_location = (kiosk_code_session? && session[:kiosk_location].present?) ? session[:kiosk_location] : check_in_params[:location]

      visitor = User.find_by_phone(@phone)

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
        @error_message = "No registered visitor found with that phone number. First-time visitors must scan their driver's license to register."
        render :new, status: :unprocessable_entity
      end
    end

    private

    def check_in_params
      params.fetch(:phone_check_in, {}).permit(:phone, :location, :visitor_type)
    end
  end
end
