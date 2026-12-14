module Admin
  module Tools
    class BlackbaudImportsController < Admin::BaseController
      def show
        @client = Blackbaud::Client.new
        @connection = AppSetting.blackbaud_connection_info
        @import_status = AppSetting.blackbaud_import_status
        @running = Blackbaud::StudentImport.running?
        @student_stats = student_stats
        @callback_url = ENV["BLACKBAUD_REDIRECT_URI"].presence || blackbaud_oauth_callback_url

        respond_to do |format|
          format.html
          format.json { render json: status_payload }
        end
      end

      def create
        @client = Blackbaud::Client.new

        unless @client.configured?
          message = "Missing Blackbaud configuration: #{@client.missing_env_vars.join(', ')}."
          return respond_error(message, status: :unprocessable_entity)
        end

        unless @client.connected?
          return respond_error("Connect to Blackbaud SKY API via OAuth before importing.", status: :unprocessable_entity)
        end

        if Blackbaud::StudentImport.running?
          return respond_error("A Blackbaud student import is already running.", status: :conflict)
        end

        Blackbaud::StudentImport.mark_queued!
        ImportBlackbaudStudentsJob.perform_later

        @import_status = AppSetting.blackbaud_import_status
        @running = true
        @student_stats = student_stats

        respond_to do |format|
          format.json { render json: status_payload, status: :accepted }
          format.html { redirect_to admin_tools_blackbaud_import_path, notice: "Blackbaud student import started." }
        end
      end

      private

      def respond_error(message, status:)
        respond_to do |format|
          format.json { render json: { error: message }, status: status }
          format.html { redirect_to admin_tools_blackbaud_import_path, alert: message }
        end
      end

      def student_stats
        {
          active: BlackbaudStudent.active.count,
          archived: BlackbaudStudent.archived.count,
          relations: BlackbaudRelation.count,
          links: BlackbaudStudentRelation.count,
          last_synced_at: BlackbaudStudent.maximum(:updated_at)
        }
      end

      def status_payload
        last_synced = @student_stats[:last_synced_at]
        {
          running: @running,
          status: @import_status["status"],
          pages_processed: @import_status["pages_processed"].to_i,
          rows_processed: @import_status["rows_processed"].to_i,
          upserted_count: @import_status["upserted_count"].to_i,
          relations_upserted_count: @import_status["relations_upserted_count"].to_i,
          links_upserted_count: @import_status["links_upserted_count"].to_i,
          archived_count: @import_status["archived_count"].to_i,
          error: @import_status["error"],
          logs: Array(@import_status["logs"]),
          students_active: @student_stats[:active],
          students_archived: @student_stats[:archived],
          relations_count: @student_stats[:relations],
          links_count: @student_stats[:links],
          last_synced_at: last_synced&.strftime("%b %-d, %Y %-I:%M %p %Z")
        }
      end
    end
  end
end
