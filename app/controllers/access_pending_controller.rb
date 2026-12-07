class AccessPendingController < ApplicationController
  def show
    if current_user.can_access_admin?
      redirect_to admin_root_path
    elsif current_user.can_access_kiosk?
      redirect_to kiosk_root_path
    end
  end
end
