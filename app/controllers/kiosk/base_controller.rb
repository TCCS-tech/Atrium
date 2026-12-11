module Kiosk
  class BaseController < ApplicationController
    allow_unauthenticated_access
    before_action :require_kiosk_access
    before_action :capture_kiosk_location

    private

    def capture_kiosk_location
      loc = params[:location].to_s.strip.downcase
      session[:kiosk_location] = loc if Visit::LOCATIONS.include?(loc)
    end

    def kiosk_visitor_type(value)
      value.to_s.presence_in(User::KIOSK_VISITOR_TYPES)
    end

    def prepare_registration
      pending = (session[:pending_scan] || {}).with_indifferent_access
      @visitor = User.new(
        firstname: pending[:firstname],
        lastname: pending[:lastname],
        date_of_birth: parse_date(pending[:date_of_birth]),
        license_state: pending[:license_state],
        user_type: kiosk_visitor_type(pending[:visitor_type]) || "guardian"
      )
      @license_number = pending[:license_number]
      @location = pending[:location]
    end

    def parse_date(value)
      return nil if value.blank?

      Date.parse(value.to_s)
    rescue Date::Error
      nil
    end

    def remember_guest_visit(visit)
      return unless kiosk_guest_mode?

      ids = Array(session[:kiosk_guest_visit_ids]).map(&:to_i)
      ids << visit.id unless ids.include?(visit.id)
      session[:kiosk_guest_visit_ids] = ids.last(10)
    end

    def guest_owns_visit?(visit)
      return true unless kiosk_guest_mode?

      Array(session[:kiosk_guest_visit_ids]).map(&:to_i).include?(visit.id)
    end
  end
end
