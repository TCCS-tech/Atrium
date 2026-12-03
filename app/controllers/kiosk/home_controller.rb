module Kiosk
  class HomeController < BaseController
    def show
      @on_campus_count = Visit.on_campus.count
    end
  end
end
