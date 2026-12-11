module Kiosk
  class RegistrationsController < BaseController
    before_action :prepare_registration

    def new
      render :new, locals: { front_scan: session[:pending_scan].present? }
    end

    def create
      @visitor.assign_attributes(registration_params)
      @visitor.role = "visitor"
      @location = if kiosk_code_session? && session[:kiosk_location].present?
        session[:kiosk_location]
      else
        params[:location].presence || @location
      end
      @visitor.assign_license!(license_number: @license_number, state: @visitor.license_state)

      if @visitor.save(context: :kiosk_registration)
        session.delete(:pending_scan)
        LicensePhotoCropper.crop_and_attach(@visitor) if @visitor.license_front_image.attached?
        visit = Visit::CheckIn.perform!(@visitor, location: @location)
        remember_guest_visit(visit)
        redirect_to kiosk_visit_path(visit)
      elsif request.format.turbo_stream? && @visitor.errors.attribute_names == [ :phone ]
        # Keep the browser's captured file and the visitor's other entries intact.
        render turbo_stream: turbo_stream.update("profile-phone-error", @visitor.errors.full_messages.to_sentence),
               status: :unprocessable_entity
      else
        render :new, formats: [ :html ], status: :unprocessable_entity
      end
    end

    private

    def registration_params
      fields = [ :phone, :license_front_image ]
      fields << :company if @visitor.vendor?
      params.expect(user: fields)
    end
  end
end
