#!/usr/bin/env ruby
# frozen_string_literal: true

# OAuth 1.0a (2-legged, HMAC-SHA256) REST client for Blackbaud OneRoster 1.1 API
# with automatic pagination (limit/offset, X-Total-Count, and Link rel="next").
#
# Progress logs go to STDERR; pure pretty-printed JSON goes to STDOUT so you can pipe:
#   just oneroster /students > tmp/students.json
#   just oneroster /users "filter:role='guardian'" > tmp/guardians.json
#
# Set ALL=0 (or pass offset:...) to fetch only a single page.

require "base64"
require "json"
require "net/http"
require "openssl"
require "securerandom"
require "uri"

CONSUMER_KEY    = ENV.fetch("ONEROSTER_API_KEY")
CONSUMER_SECRET = ENV.fetch("ONEROSTER_API_SECRET")
BASE_URL        = ENV.fetch("ONEROSTER_BASE_URL", "https://tccs.myschoolapp.com/ims/oneroster/v1p1")
SIG_METHOD      = ENV.fetch("ONEROSTER_SIG_METHOD", "HMAC-SHA256")

def rfc3986_encode(str)
  URI.encode_www_form_component(str.to_s).gsub("+", "%20").gsub("%7E", "~")
end

def oauth1_header(method, uri, query_params)
  oauth_params = {
    "oauth_consumer_key"     => CONSUMER_KEY,
    "oauth_nonce"            => SecureRandom.hex(16),
    "oauth_signature_method" => SIG_METHOD,
    "oauth_timestamp"        => Time.now.to_i.to_s,
    "oauth_version"          => "1.0"
  }

  all_params = (query_params + oauth_params.to_a)
    .map { |k, v| [ rfc3986_encode(k), rfc3986_encode(v) ] }
    .sort

  param_string = all_params.map { |k, v| "#{k}=#{v}" }.join("&")
  base_uri = "#{uri.scheme.downcase}://#{uri.host.downcase}#{uri.path}"
  base_string = [ method.upcase, rfc3986_encode(base_uri), rfc3986_encode(param_string) ].join("&")

  signing_key = "#{rfc3986_encode(CONSUMER_SECRET)}&"
  algo = SIG_METHOD == "HMAC-SHA1" ? "SHA1" : "SHA256"
  digest = OpenSSL::HMAC.digest(algo, signing_key, base_string)
  oauth_params["oauth_signature"] = Base64.strict_encode64(digest)

  header_fields = oauth_params.sort.map { |k, v| %(#{rfc3986_encode(k)}="#{rfc3986_encode(v)}") }.join(", ")
  "OAuth #{header_fields}"
end

def execute_request(method, endpoint, params: nil, json: nil, form: nil, headers: {})
  url = endpoint.start_with?("http") ? endpoint : "#{BASE_URL.chomp('/')}/#{endpoint.sub(%r{^/}, '')}"
  uri = URI(url)

  query_params = uri.query ? URI.decode_www_form(uri.query) : []
  query_params += params.to_a if params && !params.empty?

  unless query_params.empty?
    uri.query = query_params.map { |k, v| "#{rfc3986_encode(k)}=#{rfc3986_encode(v)}" }.join("&")
  end

  http = Net::HTTP.new(uri.host, uri.port)
  http.use_ssl = (uri.scheme == "https")

  request_class = case method.upcase
  when "GET"    then Net::HTTP::Get
  when "POST"   then Net::HTTP::Post
  when "PUT"    then Net::HTTP::Put
  when "PATCH"  then Net::HTTP::Patch
  when "DELETE" then Net::HTTP::Delete
  else raise "Unsupported method: #{method}"
  end

  req = request_class.new(uri.request_uri)
  req["Authorization"] = oauth1_header(method, uri, query_params)
  req["Accept"] = "application/json"

  if json
    req.body = JSON.generate(json)
    req["Content-Type"] = "application/json"
  elsif form
    req.set_form_data(form)
  end

  headers.each { |k, v| req[k] = v }

  [ uri, http.request(req) ]
end

def parse_next_link(link_header)
  return nil if link_header.nil? || link_header.empty?

  link_header.split(",").each do |part|
    if part.match(/<([^>]+)>.*rel=["']?next["']?/i)
      return Regexp.last_match(1)
    end
  end
  nil
end

def fetch_all_pages(method, endpoint, params: {})
  paginate = method.upcase == "GET" && ENV["ALL"] != "0" && !params.key?("offset")
  limit = (params["limit"] || 100).to_i
  offset = (params["offset"] || 0).to_i

  started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  page = 0
  collection_key = nil
  collected = []
  total_count = nil
  next_url = nil
  last_parsed = nil

  loop do
    page += 1
    if next_url
      uri, response = execute_request(method, next_url)
    else
      page_params = params.dup
      # Only send limit/offset on page 2+ (or if explicitly passed by caller) so single-record endpoints like /users/:id don't 400
      if paginate && page > 1
        page_params["limit"] = limit.to_s
        page_params["offset"] = offset.to_s
      end
      uri, response = execute_request(method, endpoint, params: page_params)
    end

    unless response.is_a?(Net::HTTPSuccess)
      warn "[Page #{page}] #{method.upcase} #{uri} -> #{response.code}"
      warn response.body
      abort("Request failed (#{response.code})")
    end

    parsed = JSON.parse(response.body)
    last_parsed = parsed
    total_count ||= response["X-Total-Count"]&.to_i if response["X-Total-Count"]

    # Detect collection key (first top-level Array value, e.g. "users", "orgs", "classes")
    if collection_key.nil? && parsed.is_a?(Hash)
      pair = parsed.find { |_k, v| v.is_a?(Array) }
      collection_key = pair&.first
    end

    # Single-object endpoint or pagination disabled
    unless paginate && collection_key
      warn "[Page #{page}] #{method.upcase} #{uri} -> #{response.code}"
      return parsed
    end

    batch = parsed[collection_key] || []
    collected.concat(batch)

    if total_count && total_count > 0
      pct = ((collected.size.to_f / total_count) * 100).clamp(0, 100).round(1)
      warn "[Page #{page}] #{method.upcase} #{uri} -> #{response.code} | #{collected.size} / #{total_count} #{collection_key} (#{pct}%)"
    else
      warn "[Page #{page}] #{method.upcase} #{uri} -> #{response.code} | #{collected.size} #{collection_key} fetched (+#{batch.size})"
    end

    break if batch.empty?
    break if total_count && collected.size >= total_count

    next_url = parse_next_link(response["Link"])
    if next_url.nil?
      break if batch.size < limit
      offset += batch.size
    end
  end

  elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at).round(2)
  warn "Done: #{collected.size} #{collection_key} fetched across #{page} page(s) in #{elapsed}s"

  (last_parsed || {}).merge(collection_key => collected)
end

def parse_cli_params(args)
  params = {}
  args.each do |arg|
    key, value = arg.split(":", 2)
    key, value = arg.split("=", 2) if value.nil?
    abort("Invalid param '#{arg}'. Expected key:value (e.g. limit:100)") if value.nil? || key.empty?
    params[key] = value
  end
  params
end

if __FILE__ == $PROGRAM_NAME
  endpoint = ARGV.shift
  if endpoint.nil? || endpoint.empty?
    abort("Usage: just oneroster /endpoint [param1:value1 param2:value2 ...]")
  end

  method = ENV.fetch("METHOD", "GET")
  params = parse_cli_params(ARGV)
  result = fetch_all_pages(method, endpoint, params: params)
  puts JSON.pretty_generate(result)
end
