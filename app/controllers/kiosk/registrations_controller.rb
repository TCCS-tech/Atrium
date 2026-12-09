module Kiosk
  class RegistrationsController < BaseController
    def new
      pending = (session[:pending_scan] || {}).with_indifferent_access
      @visitor = User.new(
        firstname: pending[:firstname],
        lastname: pending[:lastname],
        date_of_birth: parse_date(pending[:date_of_birth]),
        license_state: pending[:license_state],
        user_type: kiosk_visitor_type(pending[:visitor_type]) || "guardian"
      )
      @license_number = pending[:license_number]
      @location = pending[:location]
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

    def parse_date(value)
      return nil if value.blank?

      Date.parse(value.to_s)
    rescue Date::Error
      nil
    end
  end
end
