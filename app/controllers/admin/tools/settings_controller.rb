module Admin
  module Tools
    class SettingsController < Admin::BaseController
      def update
        if params.key?(:sex_offender_check_enabled)
          enabled = ActiveModel::Type::Boolean.new.cast(params[:sex_offender_check_enabled])
          AppSetting.set_sex_offender_check!(enabled)
          state = enabled ? "ON" : "OFF (checks will be skipped)"
          redirect_to admin_tools_path, notice: "Offenders.io API check turned #{state}. Local blocklist checks remain active."
          return
        end

        if params.key?(:sex_offender_recheck_days)
          days = [ params[:sex_offender_recheck_days].to_i, 0 ].max
          AppSetting.set_sex_offender_recheck_days!(days)
          msg = days.zero? ? "Offenders.io check will run on every visit." : "Offenders.io recheck interval set to every #{days} #{'day'.pluralize(days)}."
          redirect_to admin_tools_path, notice: msg
          return
        end

        if params.key?(:kiosk_access_code)
          code = params[:kiosk_access_code].to_s.strip
          AppSetting.set_kiosk_access_code!(code)
          msg = code.present? ? "Self-serve kiosk access code updated." : "Self-serve kiosk QR access disabled."
          redirect_to admin_tools_path, notice: msg
          return
        end

        if params.key?(:security_alert_sms_enabled)
          enabled = ActiveModel::Type::Boolean.new.cast(params[:security_alert_sms_enabled])
          AppSetting.set_security_alert_sms!(enabled)
          state = enabled ? "ON" : "OFF"
          redirect_to admin_tools_path, notice: "Security team SMS alert notifications turned #{state}."
          return
        end

        redirect_to admin_tools_path
      end
    end
  end
end
