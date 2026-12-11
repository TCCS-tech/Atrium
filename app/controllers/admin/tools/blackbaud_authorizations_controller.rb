require "securerandom"

module Admin
  module Tools
    class BlackbaudAuthorizationsController < Admin::BaseController
      def create
        client = Blackbaud::Client.new
        unless client.oauth_configured?
          redirect_to admin_tools_blackbaud_import_path,
            alert: "BLACKBAUD_CLIENT_ID and BLACKBAUD_CLIENT_SECRET must be set before connecting."
          return
        end

        state = SecureRandom.hex(24)
        session[:blackbaud_oauth_state] = state

        redirect_to client.authorize_url(redirect_uri: oauth_redirect_uri, state: state), allow_other_host: true
      end

      def callback
        if params[:error].present?
          description = params[:error_description].presence || params[:error]
          redirect_to admin_tools_blackbaud_import_path, alert: "Blackbaud authorization declined: #{description}"
          return
        end

        expected_state = session.delete(:blackbaud_oauth_state).to_s
        provided_state = params[:state].to_s
        if expected_state.blank? || provided_state.blank? ||
           expected_state.bytesize != provided_state.bytesize ||
           !ActiveSupport::SecurityUtils.secure_compare(expected_state, provided_state)
          redirect_to admin_tools_blackbaud_import_path, alert: "Invalid OAuth state. Please try connecting to Blackbaud again."
          return
        end

        code = params[:code].to_s.strip
        if code.blank?
          redirect_to admin_tools_blackbaud_import_path, alert: "Blackbaud did not return an authorization code."
          return
        end

        Blackbaud::Client.new.exchange_code!(code: code, redirect_uri: oauth_redirect_uri)
        redirect_to admin_tools_blackbaud_import_path, notice: "Blackbaud SKY API connected successfully."
      rescue Blackbaud::Client::Error => e
        redirect_to admin_tools_blackbaud_import_path, alert: "Blackbaud OAuth failed: #{e.message}"
      end

      def destroy
        AppSetting.clear_blackbaud_tokens!
        redirect_to admin_tools_blackbaud_import_path, notice: "Blackbaud SKY API disconnected."
      end

      private

      def oauth_redirect_uri
        ENV["BLACKBAUD_REDIRECT_URI"].presence || blackbaud_oauth_callback_url
      end
    end
  end
end
