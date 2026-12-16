module Admin
  class KioskAdminsController < BaseController
    def show
      @kiosk_access_code = AppSetting.kiosk_access_code
    end

    def update
      code = params[:kiosk_access_code].to_s.strip
      AppSetting.set_kiosk_access_code!(code)
      msg = code.present? ? "Self-serve kiosk access code updated." : "Self-serve kiosk QR access disabled."
      redirect_to kiosk_admin_path, notice: msg
    end
  end
end
