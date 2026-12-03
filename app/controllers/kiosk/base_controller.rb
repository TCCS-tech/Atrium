module Kiosk
  class BaseController < ApplicationController
    before_action :require_kiosk_access
  end
end
