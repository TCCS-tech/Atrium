class SessionsController < ApplicationController
  allow_unauthenticated_access only: %i[new google_auth failure dev_login]

  def new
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
      redirect_to after_sign_in_path_for(user), notice: "Welcome back, #{user.firstname}!"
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
