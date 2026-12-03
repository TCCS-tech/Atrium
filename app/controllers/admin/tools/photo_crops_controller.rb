module Admin
  module Tools
    class PhotoCropsController < Admin::BaseController
      def show
        @adapter = LicensePhotoCropper.current_adapter
      end

      def create
        @adapter = LicensePhotoCropper.current_adapter
        file = params[:photo]

        if file.blank?
          flash.now[:alert] = "Please capture or upload a license photo first."
          render :show, status: :unprocessable_entity
          return
        end

        @result = LicensePhotoCropper.crop_preview(
          file_path: file.tempfile.path,
          content_type: file.content_type
        )
        render :show
      end
    end
  end
end
