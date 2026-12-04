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
