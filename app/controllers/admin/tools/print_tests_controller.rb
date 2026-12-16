module Admin
  module Tools
    class PrintTestsController < Admin::BaseController
      def create
        location = PrintJob.normalize_location(params[:location])
        if location.blank?
          redirect_to admin_tools_path, alert: "Invalid printer location."
          return
        end

        job = PrintJob.enqueue_test!(location: location)
        redirect_to admin_tools_path, notice: "Queued test badge (##{job.id}) for #{location.titleize}."
      end
    end
  end
end
