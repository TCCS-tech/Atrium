module Authentication
  extend ActiveSupport::Concern

  included do
    before_action :resume_session
    before_action :accept_kiosk_access_code
    before_action :require_authentication
    helper_method :current_user, :signed_in?, :kiosk_guest_mode?, :kiosk_code_session?, :kiosk_mode_session?, :admin_session?
  end

  class_methods do
    def allow_unauthenticated_access(**options)
      skip_before_action :require_authentication, **options
    end
  end

  private

  def resume_session
    Current.user = User.find_by(id: session[:user_id]) if session[:user_id].present?
  end

  def accept_kiosk_access_code
    return if params[:code].blank?

    if AppSetting.valid_kiosk_access_code?(params[:code])
      session[:kiosk_guest_code] = params[:code].to_s.strip
    else
      session.delete(:kiosk_guest_code)
    end
  end

  def current_user
    Current.user
  end

  def signed_in?
    current_user.present?
  end

  def kiosk_code_session?
    AppSetting.valid_kiosk_access_code?(session[:kiosk_guest_code])
  end

  def kiosk_guest_mode?
    !signed_in? && kiosk_code_session?
  end

  def kiosk_mode_session?
    signed_in? && ActiveModel::Type::Boolean.new.cast(session[:kiosk_mode]) == true
  end

  def admin_session?
    signed_in? && current_user.can_access_admin? && !kiosk_mode_session?
  end

  def require_authentication
    return if signed_in?

    if kiosk_guest_mode?
      redirect_to kiosk_root_path
    else
      redirect_to new_session_path, alert: "Please sign in to continue."
    end
  end

  def require_kiosk_access
    return if current_user&.can_access_kiosk? || kiosk_guest_mode?

    if signed_in?
      redirect_to access_pending_path
    else
      redirect_to new_session_path, alert: "You do not have access to the kiosk."
    end
  end

  def require_admin
    return if admin_session?

    if current_user&.can_access_kiosk? || kiosk_guest_mode?
      redirect_to kiosk_root_path, alert: (kiosk_guest_mode? || kiosk_mode_session? ? nil : "Admin access is required for that page.")
    elsif signed_in?
      redirect_to access_pending_path
    else
      redirect_to new_session_path, alert: "Admin access is required."
    end
  end

  def start_session_for(user)
    reset_session
    session[:user_id] = user.id
    Current.user = user
  end

  def terminate_session
    reset_session
    Current.user = nil
  end
end
