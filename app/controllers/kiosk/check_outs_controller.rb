module Kiosk
  class CheckOutsController < BaseController
    def new
      scope = Visit.on_campus.joins(:visitor).includes(:visitor)
        .order(Arel.sql("LOWER(users.lastname) ASC, LOWER(users.firstname) ASC"))

      if kiosk_guest_mode?
        guest_ids = Array(session[:kiosk_guest_visit_ids]).map(&:to_i)
        scope = scope.where(id: guest_ids)
      end

      @active_visits = scope
    end

    def create
      visit, scanned_name = find_active_visit

      if visit && (params[:visit_id].blank? || guest_owns_visit?(visit))
        visit.check_out!(method: "self")
        flash[:signed_out_visitor_name] = visit.visitor.full_name
        redirect_to kiosk_root_path
      else
        msg = scanned_name.present? ? "#{scanned_name} is not currently signed in." : "User is not currently signed in."
        redirect_to new_kiosk_check_out_path, alert: msg
      end
    end

    private

    def find_active_visit
      if params[:visit_id].present?
        return [ Visit.on_campus.find_by(id: params[:visit_id]), nil ]
      end

      scan = params.fetch(:scan, {}).permit(:firstname, :lastname, :date_of_birth, :license_number, :license_state)
      scanned_name = [ scan[:firstname], scan[:lastname] ].compact_blank.join(" ").presence
      visitor = User.find_from_scan(
        license_number: scan[:license_number],
        license_state: scan[:license_state],
        firstname: scan[:firstname],
        lastname: scan[:lastname],
        date_of_birth: parse_date(scan[:date_of_birth])
      )
      [ visitor&.active_visit, visitor&.full_name || scanned_name ]
    end

    def parse_date(value)
      return nil if value.blank?

      Date.parse(value.to_s)
    rescue Date::Error
      nil
    end
  end
end
