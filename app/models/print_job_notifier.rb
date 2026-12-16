require "json"
require "set"

# Fans out print job notifications to connected SSE streams by location.
# Uses a single shared PostgreSQL LISTEN connection per process (plus local
# in-process fan-out) so idle SSE streams hold zero ActiveRecord connections.
class PrintJobNotifier
  CHANNEL = "atrium_print_jobs"

  class << self
    def notify(location:, job_id:)
      instance.notify(location: location, job_id: job_id)
    end

    def subscribe(location)
      instance.subscribe(location)
    end

    def unsubscribe(location, queue)
      instance.unsubscribe(location, queue)
    end

    def shutdown!
      instance.shutdown!
    end

    def shutting_down?
      instance.shutting_down?
    end

    def instance
      @instance ||= new
    end
  end

  def initialize
    @mutex = Mutex.new
    @subscribers = Hash.new { |h, k| h[k] = Set.new }
    @listener_thread = nil
    @shutting_down = false
  end

  def shutting_down?
    @shutting_down
  end

  def shutdown!
    @shutting_down = true
    queues = @mutex.synchronize { @subscribers.values.flat_map(&:to_a) }
    queues.each { |q| q << :shutdown }
  end

  def notify(location:, job_id:)
    loc = PrintJob.normalize_location(location)
    return if loc.blank?

    payload = { location: loc, job_id: job_id }
    dispatch_local(payload)
    pg_notify(payload)
  end

  def subscribe(location)
    loc = PrintJob.normalize_location(location)
    queue = Thread::Queue.new

    @mutex.synchronize do
      @subscribers[loc] << queue if loc.present?
      ensure_listener_started unless Rails.env.test?
    end

    queue
  end

  def unsubscribe(location, queue)
    loc = PrintJob.normalize_location(location)
    return if loc.blank?

    @mutex.synchronize do
      @subscribers[loc].delete(queue)
      @subscribers.delete(loc) if @subscribers[loc].empty?
    end
  end

  private

  def dispatch_local(payload)
    loc = payload[:location] || payload["location"]
    queues = @mutex.synchronize { @subscribers[loc]&.to_a || [] }
    queues.each { |q| q << payload }
  end

  def pg_notify(payload)
    return if Rails.env.test?

    json = JSON.generate(payload)
    ActiveRecord::Base.connection_pool.with_connection do |conn|
      conn.execute("SELECT pg_notify(#{conn.quote(CHANNEL)}, #{conn.quote(json)})")
    end
  rescue StandardError => e
    Rails.logger.warn("[PrintJobNotifier] pg_notify failed: #{e.message}")
  end

  def ensure_listener_started
    return if @listener_thread&.alive?

    @listener_thread = Thread.new do
      Thread.current.name = "print-job-pg-listener"
      listen_loop
    end
  end

  def listen_loop
    until @shutting_down
      conn = nil
      begin
        conn = open_pg_connection
        conn.exec("LISTEN #{CHANNEL}")
        Rails.logger.info("[PrintJobNotifier] Listening on PostgreSQL channel #{CHANNEL}")

        until @shutting_down
          conn.wait_for_notify(2) do |_channel, _pid, payload|
            parsed = JSON.parse(payload)
            dispatch_local(parsed)
          rescue JSON::ParserError => e
            Rails.logger.warn("[PrintJobNotifier] Invalid notify payload: #{e.message}")
          end
        end
      rescue StandardError => e
        break if @shutting_down

        Rails.logger.warn("[PrintJobNotifier] Listener disconnected (#{e.message}), retrying in 3s")
        sleep 3
      ensure
        conn&.close rescue nil
      end
    end
  end

  def open_pg_connection
    config = ActiveRecord::Base.connection_db_config.configuration_hash
    if config[:url].present?
      PG.connect(config[:url])
    else
      PG.connect(
        host: config[:host],
        port: config[:port],
        dbname: config[:database],
        user: config[:username],
        password: config[:password]
      )
    end
  end
end
