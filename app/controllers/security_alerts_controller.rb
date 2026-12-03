class SecurityAlertsController < ApplicationController
  allow_unauthenticated_access only: %i[show]

  def show
    @visit = Visit.find_by_valid_security_alert_token(params[:token])

    if @visit.nil?
      render :expired, status: :not_found
      return
    end

    @visitor = @visit.visitor
    @offenders = Array(@visit.sex_offender_raw_response["offenders"])
    @blacklist_matches = Array(@visit.alert_details["blacklist_matches"])
  end
end
