class SessionsController < ApplicationController
  allow_unauthenticated_access only: %i[new google_auth failure dev_login]

  def new
    session.delete(:kiosk_guest_code) if params[:staff] == "1"

    if signed_in?
      redirect_to after_sign_in_path_for(current_user)
    elsif kiosk_guest_mode?
      redirect_to kiosk_root_path
    end
  end

  def google_auth
    auth = request.env["omniauth.auth"]
    user = User.from_google_omniauth(auth)

    if user
      start_session_for(user)
      redirect_to after_sign_in_path_for(user)
    else
      domain = ENV.fetch("ALLOWED_GOOGLE_DOMAIN", "tccs.org")
      redirect_to new_session_path, alert: "Only @#{domain} Google accounts are authorized to sign in."
    end
  end

  def dev_login
    head :not_found and return unless Rails.env.development? || Rails.env.test?

    role = params[:role] == "admin" ? "admin" : "user"
    email = role == "admin" ? "admin@tccs.org" : "kiosk@tccs.org"

    user = User.find_or_create_by!(email: email) do |u|
      u.firstname = role == "admin" ? "Front Desk" : "Lobby"
      u.lastname = role == "admin" ? "Admin" : "Kiosk"
      u.user_type = "employee"
      u.role = role
      u.company = "Tri-City Christian School"
    end

    start_session_for(user)
    redirect_to after_sign_in_path_for(user), notice: "Signed in as #{user.full_name} (#{user.role})."
  end

  def failure
    redirect_to new_session_path, alert: "Google sign-in failed: #{params[:message].to_s.humanize}."
  end

  def enter_kiosk_mode
    code = AppSetting.kiosk_access_code
    if code.blank?
      redirect_to kiosk_admin_path, alert: "Set a kiosk access code before entering Kiosk Mode."
      return
    end

    loc = params[:location].to_s.strip.downcase
    terminate_session
    session[:kiosk_guest_code] = code

    if Visit::LOCATIONS.include?(loc)
      session[:kiosk_location] = loc
      redirect_to kiosk_root_path(location: loc)
    else
      redirect_to kiosk_root_path
    end
  end

  def destroy
    terminate_session
    redirect_to new_session_path, notice: "You have been signed out."
  end

  private

  def after_sign_in_path_for(user)
    if user.can_access_admin?
      admin_root_path
    elsif user.can_access_kiosk?
      kiosk_root_path
    else
      access_pending_path
    end
  end
end
