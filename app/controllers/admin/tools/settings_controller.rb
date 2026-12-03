module Admin
  module Tools
    class SettingsController < Admin::BaseController
      def update
        enabled = ActiveModel::Type::Boolean.new.cast(params[:sex_offender_check_enabled])
        AppSetting.set_sex_offender_check!(enabled)

        state = enabled ? "ON" : "OFF (checks will be skipped)"
        redirect_to admin_tools_path, notice: "Offenders.io API check turned #{state}. Local blacklist checks remain active."
      end
    end
  end
end
