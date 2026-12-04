module Admin
  class SmsBroadcastsController < BaseController
    def index
      @broadcasts = SmsBroadcast.includes(:sender).recent.limit(50)
      @security_alerts = Visit.includes(:visitor).where("alert_details ? 'security_sms'").recent.limit(30)
      @on_campus_sms_ready_count = User.on_campus.with_phone.count
    end

    def create
      message = params[:message].to_s.strip
      if message.blank?
        redirect_back fallback_location: admin_root_path, alert: "Please enter a message to send."
        return
      end

      broadcast = SmsBroadcast.deliver_to_on_campus!(sender: current_user, message: message)
      redirect_back fallback_location: admin_sms_broadcasts_path,
        notice: "SMS broadcast sent to #{broadcast.recipient_count} on-campus visitor(s)."
    end
  end
end
