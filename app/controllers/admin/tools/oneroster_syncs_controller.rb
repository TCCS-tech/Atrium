module Admin
  module Tools
    class OnerosterSyncsController < Admin::BaseController
      def create
        unless Oneroster::Client.new.configured?
          redirect_to admin_tools_path, alert: "ONEROSTER_API_KEY and ONEROSTER_API_SECRET must be set to sync OneRoster."
          return
        end

        result = Oneroster::Sync.perform!
        redirect_to admin_tools_path,
          notice: "OneRoster sync complete: #{result[:upserted_count]} active users synced, #{result[:archived_count]} archived (#{result[:pages_processed]} pages)."
      rescue StandardError => e
        redirect_to admin_tools_path, alert: "OneRoster sync failed: #{e.message}"
      end
    end
  end
end
