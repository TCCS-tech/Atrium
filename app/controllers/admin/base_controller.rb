module Admin
  class BaseController < ApplicationController
    before_action :require_admin
    before_action :clear_kiosk_code_mode

    private

    def clear_kiosk_code_mode
      session.delete(:kiosk_guest_code)
    end

    def paginate(scope, per_page: 100)
      total_count = scope.count
      total_pages = [ (total_count / per_page.to_f).ceil, 1 ].max
      page = params[:page].to_i
      page = 1 if page < 1
      page = total_pages if page > total_pages

      @pagination = {
        page: page,
        per_page: per_page,
        total_count: total_count,
        total_pages: total_pages,
        from: total_count.zero? ? 0 : ((page - 1) * per_page) + 1,
        to: [ page * per_page, total_count ].min
      }

      scope.offset((page - 1) * per_page).limit(per_page)
    end
  end
end
