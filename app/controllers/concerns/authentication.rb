module Authentication
  extend ActiveSupport::Concern

  included do
    before_action :resume_session
    before_action :require_authentication
    helper_method :current_user, :signed_in?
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

  def current_user
    Current.user
  end

  def signed_in?
    current_user.present?
  end

  def require_authentication
    unless signed_in?
      redirect_to new_session_path, alert: "Please sign in to continue."
    end
  end

  def require_kiosk_access
    unless current_user&.can_access_kiosk?
      redirect_to new_session_path, alert: "You do not have access to the kiosk."
    end
  end

  def require_admin
    unless current_user&.can_access_admin?
      if current_user&.can_access_kiosk?
        redirect_to kiosk_root_path, alert: "Admin access is required for that page."
      else
        redirect_to new_session_path, alert: "Admin access is required."
      end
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
