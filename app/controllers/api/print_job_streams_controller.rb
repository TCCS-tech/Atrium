module Api
  class PrintJobStreamsController < ApplicationController
    include ActionController::Live

    HEARTBEAT_INTERVAL = 20

    allow_unauthenticated_access
    skip_forgery_protection
    before_action :authenticate_print_agent!

    def show
      location = PrintJob.normalize_location(params[:location])
      if location.blank?
        render json: { error: "Invalid or missing location" }, status: :bad_request
        return
      end

      agent_meta = {
        location: location,
        hostname: params[:hostname],
        printer_name: params[:printer_name],
        platform: params[:platform],
        version: params[:version]
      }

      PrintAgent.record_heartbeat!(**agent_meta)
      ActiveRecord::Base.connection_pool.release_connection

      response.headers["Content-Type"] = "text/event-stream"
      response.headers["Cache-Control"] = "no-cache"
      response.headers["X-Accel-Buffering"] = "no"

      queue = PrintJobNotifier.subscribe(location)
      sse_write("connected", { location: location })

      reloading = Rails.application.config.reloading_enabled?
      wait_timeout = reloading ? 1 : HEARTBEAT_INTERVAL
      last_ping_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      loop do
        break if PrintJobNotifier.shutting_down?

        event = queue.pop(timeout: wait_timeout)
        break if event == :shutdown || PrintJobNotifier.shutting_down?

        if event
          sse_write("print_job", event)
        else
          # In development, release the code-reloader interlock immediately when a Ruby file changes
          # so pending requests don't block waiting for this long-lived SSE stream to close.
          break if reloading && Rails.application.reloader.check!

          now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          if now - last_ping_at >= HEARTBEAT_INTERVAL
            last_ping_at = now
            response.stream.write(": ping\n\n")
            ActiveRecord::Base.connection_pool.with_connection do
              PrintAgent.record_heartbeat!(**agent_meta)
            end
            ActiveRecord::Base.connection_pool.release_connection
          end
        end
      end
    rescue IOError, ActionController::Live::ClientDisconnected, Errno::EPIPE, Errno::ECONNRESET
      # Client disconnected normally
    ensure
      PrintJobNotifier.unsubscribe(location, queue) if defined?(queue) && queue
      response.stream.close rescue nil
    end

    private

    def sse_write(event_name, data)
      response.stream.write("event: #{event_name}\ndata: #{JSON.generate(data)}\n\n")
    end

    def authenticate_print_agent!
      expected = ENV["PRINT_AGENT_TOKEN"].to_s.strip
      return if expected.blank?

      provided = request.authorization.to_s.sub(/\ABearer\s+/i, "").strip
      provided = params[:token].to_s.strip if provided.blank?

      unless provided.present? && ActiveSupport::SecurityUtils.secure_compare(provided, expected)
        head :unauthorized
      end
    end
  end
end
