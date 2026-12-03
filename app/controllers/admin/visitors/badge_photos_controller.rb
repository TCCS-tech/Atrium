module Admin
  module Visitors
    class BadgePhotosController < Admin::BaseController
      def create
        @visitor = User.find(params[:visitor_id])

        if @visitor.license_front_image.attached? && LicensePhotoCropper.crop_and_attach(@visitor)
          redirect_to admin_visitor_path(@visitor), notice: "Re-cropped badge headshot from original license scan."
        else
          redirect_to admin_visitor_path(@visitor), alert: "Could not re-crop headshot. Ensure a front license scan is on file."
        end
      end
    end
  end
end
