module Admin
  class ToolsController < BaseController
    def show
      load_runtime_status
    end

    private

    def load_runtime_status
      @pg_timezone = ActiveRecord::Base.connection.select_value("SHOW timezone")
      @adapters = {
        photo_cropper: LicensePhotoCropper.current_adapter,
        sex_offender: SexOffenderRegistry.new.send(:adapter_name),
        sms: SmsGateway.new.send(:adapter_name),
        badge_printer: BadgePrinter.new.send(:adapter_name)
      }
      @api_keys = {
        gemini: mask_api_key(ENV["GEMINI_API_KEY"]),
        offenders: mask_api_key(ENV["OFFENDERS_IO_API_KEY"])
      }
      @offenders_usage = ApiUsageLog.monthly_offenders_summary
      @sex_offender_check_enabled = AppSetting.sex_offender_check_enabled?
      @security_alert_sms_enabled = AppSetting.security_alert_sms_enabled?
      @kiosk_access_code = AppSetting.kiosk_access_code
      @security_contacts = SecurityContact.alphabetical
    end

    def mask_api_key(value)
      key = value.to_s.strip
      return "Not set" if key.blank?

      "••••#{key.last(4)}"
    end
  end
end
