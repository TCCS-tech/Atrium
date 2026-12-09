require "base64"
require "json"
require "net/http"
require "openssl"
require "securerandom"
require "uri"

class Oneroster::Client
  DEFAULT_BASE_URL = "https://tccs.myschoolapp.com/ims/oneroster/v1p1".freeze
  DEFAULT_SIG_METHOD = "HMAC-SHA256".freeze

  def initialize(
    api_key: ENV["ONEROSTER_API_KEY"],
    api_secret: ENV["ONEROSTER_API_SECRET"],
    base_url: ENV.fetch("ONEROSTER_BASE_URL", DEFAULT_BASE_URL),
    sig_method: ENV.fetch("ONEROSTER_SIG_METHOD", DEFAULT_SIG_METHOD)
  )
    @api_key = api_key
    @api_secret = api_secret
    @base_url = base_url
    @sig_method = sig_method
  end

  def configured?
    @api_key.present? && @api_secret.present?
  end

  # Yields one page (Array of user hashes) at a time so memory stays O(1) regardless of school size.
  def each_user_page(limit: 100)
    raise "Missing ONEROSTER_API_KEY or ONEROSTER_API_SECRET" unless configured?

    offset = 0
    next_url = nil
    page = 0

    loop do
      page += 1
      uri, response = if next_url
        get(next_url)
      else
        get("/users", params: { "limit" => limit.to_s, "offset" => offset.to_s })
      end

      unless response.is_a?(Net::HTTPSuccess)
        raise "OneRoster request failed (#{response.code}) on #{uri}: #{response.body.to_s.truncate(300)}"
      end

      parsed = JSON.parse(response.body)
      users = Array(parsed["users"])
      total_count = response["X-Total-Count"]&.to_i

      yield users, page, total_count

      break if users.empty?
      break if total_count && (offset + users.size) >= total_count

      next_url = parse_next_link(response["Link"])
      if next_url.nil?
        break if users.size < limit
        offset += users.size
      end
    end
  end

  private

  def get(endpoint, params: {})
    url = endpoint.start_with?("http") ? endpoint : "#{@base_url.chomp('/')}/#{endpoint.sub(%r{^/}, '')}"
    uri = URI(url)

    query_params = uri.query ? URI.decode_www_form(uri.query) : []
    query_params += params.to_a if params.present?

    if query_params.any?
      uri.query = query_params.map { |k, v| "#{rfc3986_encode(k)}=#{rfc3986_encode(v)}" }.join("&")
    end

    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = (uri.scheme == "https")
    http.open_timeout = 10
    http.read_timeout = 30

    req = Net::HTTP::Get.new(uri.request_uri)
    req["Authorization"] = oauth1_header("GET", uri, query_params)
    req["Accept"] = "application/json"

    [ uri, http.request(req) ]
  end

  def rfc3986_encode(str)
    URI.encode_www_form_component(str.to_s).gsub("+", "%20").gsub("%7E", "~")
  end

  def oauth1_header(method, uri, query_params)
    oauth_params = {
      "oauth_consumer_key"     => @api_key,
      "oauth_nonce"            => SecureRandom.hex(16),
      "oauth_signature_method" => @sig_method,
      "oauth_timestamp"        => Time.now.to_i.to_s,
      "oauth_version"          => "1.0"
    }

    all_params = (query_params + oauth_params.to_a)
      .map { |k, v| [ rfc3986_encode(k), rfc3986_encode(v) ] }
      .sort

    param_string = all_params.map { |k, v| "#{k}=#{v}" }.join("&")
    base_uri = "#{uri.scheme.downcase}://#{uri.host.downcase}#{uri.path}"
    base_string = [ method.upcase, rfc3986_encode(base_uri), rfc3986_encode(param_string) ].join("&")

    signing_key = "#{rfc3986_encode(@api_secret)}&"
    algo = @sig_method == "HMAC-SHA1" ? "SHA1" : "SHA256"
    digest = OpenSSL::HMAC.digest(algo, signing_key, base_string)
    oauth_params["oauth_signature"] = Base64.strict_encode64(digest)

    header_fields = oauth_params.sort.map { |k, v| %(#{rfc3986_encode(k)}="#{rfc3986_encode(v)}") }.join(", ")
    "OAuth #{header_fields}"
  end

  def parse_next_link(link_header)
    return nil if link_header.blank?

    link_header.split(",").each do |part|
      if part.match(/<([^>]+)>.*rel=["']?next["']?/i)
        return Regexp.last_match(1)
      end
    end
    nil
  end
end
