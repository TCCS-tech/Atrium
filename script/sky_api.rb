#!/usr/bin/env ruby
# frozen_string_literal: true

# OAuth 2.0 (Authorization Code) REST client for Blackbaud SKY API.
#
# Setup:
#   1. Ensure BLACKBAUD_CLIENT_ID, BLACKBAUD_CLIENT_SECRET, and BLACKBAUD_SUBSCRIPTION_KEY
#      are set in .env (and that BLACKBAUD_REDIRECT_URI is registered in your Blackbaud app).
#   2. Authenticate once (stores tokens in tmp/sky_api_tokens.json):
#        just sky auth
#      Or if your registered redirect URI is not localhost:
#        just sky auth --manual
#
# Usage:
#   just sky auth [--manual]          # Run OAuth 2.0 login flow & save tokens
#   just sky refresh                  # Refresh access token using saved refresh_token
#   just sky token                    # Show token status & environment metadata
#   just sky export <list_id>         # Export an advanced list (paginated & flattened)
#   just sky /school/v1/roles         # GET a SKY API endpoint
#   just sky /school/v1/users/extended base_role_ids:14
#   ALL=1 just sky /school/v1/roles   # Follow next_link pagination automatically
#
# Progress logs go to STDERR; pretty-printed JSON goes to STDOUT so you can pipe to jq.

require "base64"
require "fileutils"
require "json"
require "net/http"
require "securerandom"
require "socket"
require "time"
require "uri"

CLIENT_ID         = ENV["BLACKBAUD_CLIENT_ID"]
CLIENT_SECRET     = ENV["BLACKBAUD_CLIENT_SECRET"]
SUBSCRIPTION_KEY  = ENV["BLACKBAUD_SUBSCRIPTION_KEY"]&.strip
AUTHORIZATION_URL = ENV.fetch("BLACKBAUD_AUTHORIZATION_URL", "https://app.blackbaud.com/oauth/authorize")
ACCESS_TOKEN_URL  = ENV.fetch("BLACKBAUD_ACCESS_TOKEN_URL", "https://oauth2.sky.blackbaud.com/token")
BASE_URL          = ENV.fetch("BLACKBAUD_BASE_URL", "https://api.sky.blackbaud.com")
REDIRECT_URI      = ENV.fetch("BLACKBAUD_REDIRECT_URI", "http://localhost:8765/callback")
ENVIRONMENT_ID    = ENV["BLACKBAUD_ENVIRONMENT_ID"]
SCOPE             = ENV["BLACKBAUD_SCOPE"]
TOKEN_FILE        = ENV.fetch("BLACKBAUD_TOKEN_FILE", File.expand_path("../tmp/sky_api_tokens.json", __dir__))

def build_authorize_url(state)
  abort("BLACKBAUD_CLIENT_ID is required.") if CLIENT_ID.nil? || CLIENT_ID.empty?

  params = {
    "client_id"     => CLIENT_ID,
    "response_type" => "code",
    "redirect_uri"  => REDIRECT_URI,
    "state"         => state
  }
  params["scope"] = SCOPE if SCOPE && !SCOPE.empty?
  params["environment_id"] = ENVIRONMENT_ID if ENVIRONMENT_ID && !ENVIRONMENT_ID.empty?

  uri = URI(AUTHORIZATION_URL)
  uri.query = URI.encode_www_form(params)
  uri.to_s
end

def token_request(form_params)
  abort("BLACKBAUD_CLIENT_ID is required.") if CLIENT_ID.nil? || CLIENT_ID.empty?
  abort("BLACKBAUD_CLIENT_SECRET is required.") if CLIENT_SECRET.nil? || CLIENT_SECRET.empty?

  uri = URI(ACCESS_TOKEN_URL)
  http = Net::HTTP.new(uri.host, uri.port)
  http.use_ssl = (uri.scheme == "https")

  req = Net::HTTP::Post.new(uri.request_uri)
  credentials = Base64.strict_encode64("#{CLIENT_ID}:#{CLIENT_SECRET}")
  req["Authorization"] = "Basic #{credentials}"
  req["Accept"] = "application/json"
  req.set_form_data(form_params)

  res = http.request(req)
  unless res.is_a?(Net::HTTPSuccess)
    warn "Token request failed (#{res.code}):"
    warn res.body
    abort("OAuth token request failed")
  end

  data = JSON.parse(res.body)
  now = Time.now.to_i
  data["obtained_at"] = now
  data["expires_at"] = now + data["expires_in"].to_i if data["expires_in"]
  save_tokens(data)
  data
end

def save_tokens(data)
  FileUtils.mkdir_p(File.dirname(TOKEN_FILE))
  File.write(TOKEN_FILE, "#{JSON.pretty_generate(data)}\n")
  File.chmod(0o600, TOKEN_FILE)
end

def load_tokens
  unless File.exist?(TOKEN_FILE)
    abort("No saved tokens found at #{TOKEN_FILE}. Run `just sky auth` first.")
  end
  JSON.parse(File.read(TOKEN_FILE))
end

def refresh_tokens(tokens = load_tokens)
  refresh_token = tokens["refresh_token"]
  abort("No refresh_token available. Run `just sky auth` to re-authenticate.") if refresh_token.nil? || refresh_token.empty?

  warn "Refreshing access token..."
  token_request(
    "grant_type"    => "refresh_token",
    "refresh_token" => refresh_token
  )
end

def valid_access_token
  tokens = load_tokens
  expires_at = tokens["expires_at"].to_i
  if expires_at > 0 && Time.now.to_i >= (expires_at - 60)
    tokens = refresh_tokens(tokens)
  end
  tokens.fetch("access_token")
end

def wait_for_local_callback(redirect_uri, expected_state)
  uri = URI(redirect_uri)
  host = uri.host || "127.0.0.1"
  port = uri.port || 8765
  expected_path = uri.path.empty? ? "/" : uri.path

  server = TCPServer.new(host, port)
  warn "Listening for OAuth callback on #{redirect_uri} ..."

  loop do
    client = server.accept
    request_line = client.gets
    next unless request_line

    # Drain headers
    while (line = client.gets) && line != "\r\n" && !line.empty?; end

    _method, target, _version = request_line.split(" ", 3)
    req_uri = URI.parse("http://#{host}:#{port}#{target}")

    if req_uri.path != expected_path
      client.print "HTTP/1.1 404 Not Found\r\nContent-Length: 9\r\nConnection: close\r\n\r\nNot Found"
      client.close
      next
    end

    query = URI.decode_www_form(req_uri.query.to_s).to_h

    if query["error"]
      body = "OAuth error: #{query['error']} - #{query['error_description']}"
      client.print "HTTP/1.1 400 Bad Request\r\nContent-Type: text/plain\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}"
      client.close
      abort(body)
    end

    if query["state"] != expected_state
      body = "State mismatch. Please try authenticating again."
      client.print "HTTP/1.1 400 Bad Request\r\nContent-Type: text/plain\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}"
      client.close
      abort(body)
    end

    html = <<~HTML
      <!doctype html>
      <html>
        <body style="font-family: system-ui, sans-serif; padding: 2rem;">
          <h2>Blackbaud SKY API Authorized</h2>
          <p>Tokens have been saved. You can close this tab and return to your terminal.</p>
        </body>
      </html>
    HTML
    client.print "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: #{html.bytesize}\r\nConnection: close\r\n\r\n#{html}"
    client.close
    return query.fetch("code")
  end
ensure
  server&.close
end

def prompt_for_manual_code(expected_state)
  warn ""
  warn "After approving access in your browser, paste the full redirected URL (or just the `code` value) here:"
  $stderr.print "> "
  input = $stdin.gets&.strip
  abort("No code provided.") if input.nil? || input.empty?

  if input.include?("://")
    query = URI.decode_www_form(URI(input).query.to_s).to_h
    abort("OAuth error: #{query['error']} - #{query['error_description']}") if query["error"]
    if query["state"] && query["state"] != expected_state
      abort("State mismatch! Expected #{expected_state}, got #{query['state']}.")
    end
    query.fetch("code") { abort("Could not find `code` parameter in URL.") }
  else
    input
  end
end

def cmd_auth(manual: false)
  state = SecureRandom.hex(16)
  auth_url = build_authorize_url(state)
  redirect = URI(REDIRECT_URI)
  is_local = %w[localhost 127.0.0.1].include?(redirect.host) && redirect.scheme == "http"

  warn "Authorize URL:"
  warn "  #{auth_url}"
  warn ""

  # Open browser automatically on macOS if available
  if RUBY_PLATFORM.include?("darwin")
    system("open", auth_url)
  end

  code = if !manual && is_local
    wait_for_local_callback(REDIRECT_URI, state)
  else
    prompt_for_manual_code(state)
  end

  warn "Exchanging authorization code for tokens..."
  tokens = token_request(
    "grant_type"   => "authorization_code",
    "code"         => code,
    "redirect_uri" => REDIRECT_URI
  )

  warn "Saved tokens to #{TOKEN_FILE}"
  print_token_summary(tokens)
end

def print_token_summary(tokens)
  summary = tokens.reject { |k, _| %w[access_token refresh_token].include?(k) }
  summary["access_token_preview"] = "#{tokens['access_token'].to_s[0, 12]}..." if tokens["access_token"]
  summary["has_refresh_token"] = !tokens["refresh_token"].to_s.empty?
  if tokens["expires_at"]
    remaining = tokens["expires_at"].to_i - Time.now.to_i
    summary["expires_at_iso"] = Time.at(tokens["expires_at"].to_i).iso8601
    summary["expires_in_remaining_seconds"] = remaining
  end
  puts JSON.pretty_generate(summary)
end

def execute_request(method, endpoint, params: {}, body: nil)
  url = endpoint.start_with?("http") ? endpoint : "#{BASE_URL.chomp('/')}/#{endpoint.sub(%r{^/}, '')}"
  uri = URI(url)

  unless params.empty?
    existing = uri.query ? URI.decode_www_form(uri.query) : []
    uri.query = URI.encode_www_form(existing + params.to_a)
  end

  http = Net::HTTP.new(uri.host, uri.port)
  http.use_ssl = (uri.scheme == "https")

  request_class = case method.upcase
  when "GET"    then Net::HTTP::Get
  when "POST"   then Net::HTTP::Post
  when "PUT"    then Net::HTTP::Put
  when "PATCH"  then Net::HTTP::Patch
  when "DELETE" then Net::HTTP::Delete
  else abort("Unsupported HTTP method: #{method}")
  end

  if SUBSCRIPTION_KEY.nil? || SUBSCRIPTION_KEY.empty?
    abort("BLACKBAUD_SUBSCRIPTION_KEY is required to call SKY API endpoints (sent as Bb-Api-Subscription-Key header).")
  end

  req = request_class.new(uri.request_uri)
  req["Authorization"] = "Bearer #{valid_access_token}"
  req["Bb-Api-Subscription-Key"] = SUBSCRIPTION_KEY
  req["Accept"] = "application/json"

  if body
    req.body = body
    req["Content-Type"] = "application/json"
  end

  [ uri, http.request(req) ]
end

def parse_cli_params(args)
  params = {}
  args.each do |arg|
    key, value = arg.split(":", 2)
    key, value = arg.split("=", 2) if value.nil?
    abort("Invalid param '#{arg}'. Expected key:value or key=value") if value.nil? || key.empty?
    params[key] = value
  end
  params
end

def resolve_next_link(current_uri, next_link)
  return nil if next_link.nil? || next_link.empty?
  return next_link if next_link.start_with?("http://", "https://")

  # SKY API next_link values often omit the API product prefix (e.g. "/v1/users/..." instead of "/school/v1/users/...")
  if next_link.start_with?("/v") && (match = current_uri.path.match(%r{^(/[^/]+)(?=/v\d+/)}))
    prefix = match[1]
    return "#{prefix}#{next_link}" unless next_link.start_with?("#{prefix}/")
  end

  next_link
end

def cmd_request(endpoint, args)
  method = ENV.fetch("METHOD", "GET")
  body = ENV["BODY"]
  params = parse_cli_params(args)
  follow_all = method.upcase == "GET" && ENV["ALL"] == "1"

  page = 0
  next_url = nil
  collected = []
  last_parsed = nil

  loop do
    page += 1
    uri, res = if next_url
      execute_request(method, next_url)
    else
      execute_request(method, endpoint, params: params, body: body)
    end

    warn "[Page #{page}] #{method.upcase} #{uri} -> #{res.code}"

    unless res.is_a?(Net::HTTPSuccess)
      warn res.body
      if %w[401 403].include?(res.code) && (SUBSCRIPTION_KEY.nil? || SUBSCRIPTION_KEY.empty?)
        warn "Hint: BLACKBAUD_SUBSCRIPTION_KEY is not set. Most SKY API endpoints require the Bb-Api-Subscription-Key header."
      end
      abort("Request failed (#{res.code})")
    end

    parsed = res.body.to_s.strip.empty? ? {} : JSON.parse(res.body)
    last_parsed = parsed

    if follow_all && parsed.is_a?(Hash) && parsed["value"].is_a?(Array)
      collected.concat(parsed["value"])
      warn "  Collected #{collected.size} item(s)..."
      next_url = resolve_next_link(uri, parsed["next_link"])
      break if next_url.nil?
    else
      if parsed.is_a?(Hash) && parsed["next_link"] && !parsed["next_link"].empty?
        warn "More pages available (next_link present). Re-run with ALL=1 to fetch all pages."
      end
      puts JSON.pretty_generate(parsed)
      return
    end
  end

  result = (last_parsed || {}).merge("value" => collected)
  result["count"] = collected.size if result.key?("count")
  puts JSON.pretty_generate(result)
end

ADVANCED_LIST_ENDPOINT = "/school/v1/lists/advanced"

def flatten_list_row(row)
  return row unless row.is_a?(Hash) && row["columns"].is_a?(Array)

  record = {}
  row["columns"].each do |col|
    next unless col.is_a?(Hash)

    name = col["name"]
    next if name.nil? || name.to_s.empty?

    key = name.to_s
    value = col["value"]
    if record.key?(key)
      record[key] = [ record[key] ] unless record[key].is_a?(Array)
      record[key] << value
    else
      record[key] = value
    end
  end
  record
end

def extract_list_rows(parsed)
  return [] unless parsed.is_a?(Hash)

  rows = parsed.dig("results", "rows")
  return [] unless rows.is_a?(Array)

  rows.map { |row| flatten_list_row(row) }
end

def cmd_export_list(args)
  out_path = ENV["OUT"]
  positional = []

  i = 0
  while i < args.length
    case args[i]
    when "--out", "-o"
      out_path = args[i + 1]
      abort("Missing file path for #{args[i]}") if out_path.nil? || out_path.empty?
      i += 2
    else
      positional << args[i]
      i += 1
    end
  end

  list_id = nil
  if !positional.empty? && !positional.first.include?(":") && !positional.first.include?("=")
    list_id = positional.shift
  end

  params = parse_cli_params(positional)
  list_id ||= params.delete("list_id")

  if list_id.nil? || list_id.to_s.empty?
    abort("Usage: just sky export <list_id> [key:value ...] [--out <path>]")
  end

  requested_page = params.delete("page")
  single_page = !requested_page.nil?
  page = single_page ? requested_page.to_i : 1
  if single_page && (!requested_page.match?(/\A\d+\z/) || page < 1)
    abort("Invalid page '#{requested_page}'. Expected a positive integer.")
  end

  page_size_param = params["page_size"]
  expected_page_size = page_size_param&.match?(/\A\d+\z/) ? page_size_param.to_i : nil
  if page_size_param && (expected_page_size.nil? || expected_page_size < 1)
    abort("Invalid page_size '#{page_size_param}'. Expected a positive integer.")
  end

  endpoint = "#{ADVANCED_LIST_ENDPOINT}/#{URI.encode_www_form_component(list_id.to_s)}"
  collected = []

  loop do
    uri, res = execute_request("GET", endpoint, params: params.merge("page" => page.to_s))
    warn "[Page #{page}] GET #{uri} -> #{res.code}"

    unless res.is_a?(Net::HTTPSuccess)
      warn res.body
      if %w[401 403].include?(res.code) && (SUBSCRIPTION_KEY.nil? || SUBSCRIPTION_KEY.empty?)
        warn "Hint: BLACKBAUD_SUBSCRIPTION_KEY is not set. Most SKY API endpoints require the Bb-Api-Subscription-Key header."
      end
      abort("Request failed (#{res.code})")
    end

    parsed = res.body.to_s.strip.empty? ? {} : JSON.parse(res.body)
    rows = extract_list_rows(parsed)
    break if rows.empty?

    collected.concat(rows)
    warn "  Collected #{rows.size} row(s) on page #{page} (total: #{collected.size})..."

    break if single_page
    break if expected_page_size && rows.size < expected_page_size

    page += 1
  end

  output = JSON.pretty_generate(
    "count"   => collected.size,
    "results" => collected
  )

  if out_path && !out_path.empty?
    FileUtils.mkdir_p(File.dirname(out_path))
    File.write(out_path, "#{output}\n")
    warn "Saved #{collected.size} row(s) (#{output.bytesize} bytes) to #{out_path}"
  else
    puts output
  end
end

if __FILE__ == $PROGRAM_NAME
  command = ARGV.shift
  case command
  when nil, "", "-h", "--help", "help"
    warn <<~USAGE
      Usage:
        just sky auth [--manual]                  Authenticate via OAuth 2.0 and save tokens
        just sky refresh                          Refresh the saved access token
        just sky token                            Inspect saved token metadata & expiry
        just sky export <list_id> [key:value ...] Export an advanced list (paginates & flattens rows/columns)
        just sky <endpoint> [key:value ...]       Call a SKY API endpoint (e.g. /school/v1/roles)

      Export options:
        --out <path>, -o <path>       Save exported JSON to a file (or set OUT=<path>)
        page:<n>                      Fetch only page <n> (default: fetch all pages)
        page_size:<n>                 Number of rows per page (optional)

      Environment variables:
        BLACKBAUD_CLIENT_ID           (required)
        BLACKBAUD_CLIENT_SECRET       (required)
        BLACKBAUD_SUBSCRIPTION_KEY    (required by most SKY API endpoints)
        BLACKBAUD_REDIRECT_URI        (default: http://localhost:8765/callback)
        BLACKBAUD_ENVIRONMENT_ID      (optional)
        BLACKBAUD_SCOPE               (optional, e.g. eduk.r)
        BLACKBAUD_BASE_URL            (default: https://api.sky.blackbaud.com)
        ALL=1                         Follow next_link pagination on GET requests
        METHOD=POST BODY='{...}'      Send non-GET requests
    USAGE
    exit(command ? 0 : 1)
  when "auth"
    cmd_auth(manual: ARGV.include?("--manual"))
  when "refresh"
    tokens = refresh_tokens
    warn "Refreshed and saved tokens to #{TOKEN_FILE}"
    print_token_summary(tokens)
  when "token"
    print_token_summary(load_tokens)
  when "export"
    cmd_export_list(ARGV)
  else
    cmd_request(command, ARGV)
  end
end
