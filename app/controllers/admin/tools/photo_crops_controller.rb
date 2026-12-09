module Admin
  module Tools
    class PhotoCropsController < Admin::BaseController
      def show
        @adapter = LicensePhotoCropper.current_adapter
        @prompt = AppSetting.photo_cropper_prompt
      end

      def create
        @adapter = LicensePhotoCropper.current_adapter
        @prompt = AppSetting.photo_cropper_prompt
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

      def update
        if params[:reset].present?
          AppSetting.set_photo_cropper_prompt!(AppSetting::DEFAULT_PHOTO_CROPPER_PROMPT)
          redirect_to admin_tools_photo_crop_path, notice: "Photo cropper prompt reset to default."
        else
          AppSetting.set_photo_cropper_prompt!(params[:prompt])
          redirect_to admin_tools_photo_crop_path, notice: "Photo cropper prompt saved."
        end
      end
    end
  end
end
