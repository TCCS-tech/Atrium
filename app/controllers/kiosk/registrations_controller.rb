module Kiosk
  class RegistrationsController < BaseController
    def new
      prepare_registration
      render :new, locals: { front_scan: session[:pending_scan].present? }
    end

    def create
      @visitor = User.new(registration_params)
      @visitor.role = "visitor"
      @license_number = params[:license_number]
      @location = if kiosk_code_session? && session[:kiosk_location].present?
        session[:kiosk_location]
      else
        params[:location].presence || session.dig(:pending_scan, "location")
      end
      @visitor.assign_license!(license_number: @license_number, state: @visitor.license_state)

      if @visitor.save(context: :kiosk_registration)
        session.delete(:pending_scan)
        LicensePhotoCropper.crop_and_attach(@visitor) if @visitor.license_front_image.attached?
        visit = Visit::CheckIn.perform!(@visitor, location: @location)
        remember_guest_visit(visit)
        redirect_to kiosk_visit_path(visit)
      else
        render :new, status: :unprocessable_entity
      end
    end

    private

    def registration_params
      params.expect(user: [ :firstname, :lastname, :date_of_birth, :phone, :email, :company, :user_type, :license_state, :license_front_image ])
    end
  end
end
