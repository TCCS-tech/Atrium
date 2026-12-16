module Admin
  module Tools
    class ScreeningsController < Admin::BaseController
      def create
        visitor = User.new(
          firstname: params[:firstname],
          lastname: params[:lastname],
          date_of_birth: parse_date(params[:date_of_birth]),
          phone: params[:phone]
        )

        @screening_input = visitor
        @screening_result = VisitorScreening.run(visitor)

        @pg_timezone = ActiveRecord::Base.connection.select_value("SHOW timezone")
        @adapters = {
          photo_cropper: LicensePhotoCropper.current_adapter,
          sex_offender: SexOffenderRegistry.new.send(:adapter_name),
          sms: SmsGateway.new.send(:adapter_name),
          badge_printer: BadgePrinter.adapter_name
        }
        @print_agents = PrintAgent.status_by_location
        @print_modes = AppSetting.print_modes_by_location
        @recent_print_jobs = PrintJob.includes(visit: :visitor).recent.limit(8)
        @api_keys = {
          gemini: mask_api_key(ENV["GEMINI_API_KEY"]),
          offenders: mask_api_key(ENV["OFFENDERS_IO_API_KEY"])
        }
        @offenders_usage = ApiUsageLog.monthly_offenders_summary
        @gemini_usage = GeminiBudget.summary
        @sex_offender_check_enabled = AppSetting.sex_offender_check_enabled?
        @security_alert_sms_enabled = AppSetting.security_alert_sms_enabled?
        @kiosk_access_code = AppSetting.kiosk_access_code
        @security_contacts = SecurityContact.alphabetical
        @oneroster_stats = {
          configured: Oneroster::Client.new.configured?,
          parents: OnerosterUser.parents.count,
          students: OnerosterUser.students.count,
          teachers: OnerosterUser.teachers.count,
          archived: OnerosterUser.archived.count,
          last_synced_at: OnerosterUser.maximum(:updated_at)
        }
        @blackbaud_stats = {
          configured: Blackbaud::Client.new.configured?,
          connected: AppSetting.blackbaud_connected?,
          students: BlackbaudStudent.active.count,
          archived: BlackbaudStudent.archived.count,
          last_synced_at: BlackbaudStudent.maximum(:updated_at)
        }

        render "admin/tools/show"
      end

      private

      def mask_api_key(value)
        key = value.to_s.strip
        return "Not set" if key.blank?

        "••••#{key.last(4)}"
      end

      def parse_date(value)
        return nil if value.blank?

        Date.parse(value.to_s)
      rescue Date::Error
        nil
      end
    end
  end
end
