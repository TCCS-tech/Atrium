require "base64"
require "json"
require "net/http"
require "uri"

class Blackbaud::Client
  DEFAULT_AUTHORIZATION_URL = "https://app.blackbaud.com/oauth/authorize".freeze
  DEFAULT_ACCESS_TOKEN_URL = "https://oauth2.sky.blackbaud.com/token".freeze
  DEFAULT_BASE_URL = "https://api.sky.blackbaud.com".freeze
  DEFAULT_SCOPE = "eduk.r".freeze

  class Error < StandardError; end
  class AuthorizationError < Error; end

  def initialize(
    client_id: ENV["BLACKBAUD_CLIENT_ID"],
    client_secret: ENV["BLACKBAUD_CLIENT_SECRET"],
    subscription_key: ENV["BLACKBAUD_SUBSCRIPTION_KEY"],
    authorization_url: ENV.fetch("BLACKBAUD_AUTHORIZATION_URL", DEFAULT_AUTHORIZATION_URL),
    access_token_url: ENV.fetch("BLACKBAUD_ACCESS_TOKEN_URL", DEFAULT_ACCESS_TOKEN_URL),
    base_url: ENV.fetch("BLACKBAUD_BASE_URL", DEFAULT_BASE_URL),
    environment_id: ENV["BLACKBAUD_ENVIRONMENT_ID"],
    scope: ENV.fetch("BLACKBAUD_SCOPE", DEFAULT_SCOPE)
  )
    @client_id = client_id.to_s.strip.presence
    @client_secret = client_secret.to_s.strip.presence
    @subscription_key = subscription_key.to_s.strip.presence
    @authorization_url = authorization_url
    @access_token_url = access_token_url
    @base_url = base_url
    @environment_id = environment_id.to_s.strip.presence
    @scope = scope.to_s.strip.presence
  end

  def configured?
    @client_id.present? && @client_secret.present? && @subscription_key.present?
  end

  def oauth_configured?
    @client_id.present? && @client_secret.present?
  end

  def connected?
    AppSetting.blackbaud_connected?
  end

  def missing_env_vars
    missing = []
    missing << "BLACKBAUD_CLIENT_ID" if @client_id.blank?
    missing << "BLACKBAUD_CLIENT_SECRET" if @client_secret.blank?
    missing << "BLACKBAUD_SUBSCRIPTION_KEY" if @subscription_key.blank?
    missing
  end

  def authorize_url(redirect_uri:, state:)
    raise AuthorizationError, "Missing BLACKBAUD_CLIENT_ID or BLACKBAUD_CLIENT_SECRET" unless oauth_configured?

    params = {
      "client_id" => @client_id,
      "response_type" => "code",
      "redirect_uri" => redirect_uri,
      "state" => state
    }
    params["scope"] = @scope if @scope.present?
    params["environment_id"] = @environment_id if @environment_id.present?

    uri = URI(@authorization_url)
    uri.query = URI.encode_www_form(params)
    uri.to_s
  end

  def exchange_code!(code:, redirect_uri:)
    raise AuthorizationError, "Missing BLACKBAUD_CLIENT_ID or BLACKBAUD_CLIENT_SECRET" unless oauth_configured?

    data = token_request(
      "grant_type" => "authorization_code",
      "code" => code,
      "redirect_uri" => redirect_uri
    )
    AppSetting.save_blackbaud_tokens!(data, authorization_code: code)
    data
  end

  def refresh_access_token!
    raise AuthorizationError, "Missing BLACKBAUD_CLIENT_ID or BLACKBAUD_CLIENT_SECRET" unless oauth_configured?

    refresh_token = AppSetting.blackbaud_refresh_token
    raise AuthorizationError, "Blackbaud is not connected. Please authorize via the Blackbaud Import page first." if refresh_token.blank?

    data = token_request(
      "grant_type" => "refresh_token",
      "refresh_token" => refresh_token
    )
    AppSetting.save_blackbaud_tokens!(data)
    data.fetch("access_token")
  end

  def valid_access_token!(on_refresh: nil)
    token = AppSetting.blackbaud_access_token
    expires_at = AppSetting.blackbaud_token_expires_at

    if token.blank? || expires_at.nil? || Time.zone.now >= (expires_at - 60.seconds)
      on_refresh&.call
      refresh_access_token!
    else
      token
    end
  end

  # Yields one page (Array of flattened row hashes) at a time from a SKY API Advanced List
  # so memory stays O(1) regardless of list size.
  def each_advanced_list_page(list_id:, page_size: nil, on_refresh: nil)
    raise Error, "Missing #{missing_env_vars.join(', ')}" unless configured?

    encoded_id = URI.encode_www_form_component(list_id.to_s)
    page = 1

    loop do
      query_params = { "page" => page.to_s }
      query_params["page_size"] = page_size.to_s if page_size.present?
      endpoint = "/school/v1/lists/advanced/#{encoded_id}?#{URI.encode_www_form(query_params)}"

      uri, response = get_with_auto_refresh(endpoint, on_refresh:)
      unless response.is_a?(Net::HTTPSuccess)
        raise Error, "Blackbaud SKY API request failed (#{response.code}) on #{uri}: #{response.body.to_s.truncate(300)}"
      end

      parsed = response.body.to_s.strip.empty? ? {} : JSON.parse(response.body)
      rows = extract_advanced_list_rows(parsed)
      break if rows.empty?

      yield rows, page, uri.to_s

      break if page_size.present? && rows.size < page_size.to_i

      page += 1
    end
  end

  def extract_advanced_list_rows(parsed)
    return [] unless parsed.is_a?(Hash)

    rows = parsed.dig("results", "rows")
    return [] unless rows.is_a?(Array)

    rows.map { |row| flatten_list_row(row) }
  end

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

  # Yields one page (Array of user hashes) at a time so memory stays O(1) regardless of school size.
  def each_user_page(role_id:, on_refresh: nil)
    raise Error, "Missing #{missing_env_vars.join(', ')}" unless configured?

    next_url = "/school/v1/users?roles=#{URI.encode_www_form_component(role_id.to_s)}"
    page = 0
    seen_urls = Set.new

    loop do
      break if next_url.blank? || seen_urls.include?(next_url)

      seen_urls.add(next_url)
      page += 1

      uri, response = get_with_auto_refresh(next_url, on_refresh:)
      unless response.is_a?(Net::HTTPSuccess)
        raise Error, "Blackbaud SKY API request failed (#{response.code}) on #{uri}: #{response.body.to_s.truncate(300)}"
      end

      parsed = JSON.parse(response.body)
      users = Array(parsed["value"])

      yield users, page, uri.to_s

      break if users.empty?

      next_url = resolve_next_link(uri, parsed["next_link"])
    end
  end

  def resolve_next_link(current_uri, next_link)
    return nil if next_link.blank?
    return next_link if next_link.start_with?("http://", "https://")

    # Blackbaud SKY API next_link values often omit the API product prefix (e.g. "/v1/users/..." instead of "/school/v1/users/...")
    if next_link.start_with?("/v") && (match = current_uri.path.match(%r{^(/[^/]+)(?=/v\d+/)}))
      prefix = match[1]
      return "#{prefix}#{next_link}" unless next_link.start_with?("#{prefix}/")
    end

    next_link
  end

  private

  def get_with_auto_refresh(endpoint, on_refresh: nil)
    access_token = valid_access_token!(on_refresh:)
    uri, response = get(endpoint, access_token:)

    if response.code == "401"
      on_refresh&.call
      access_token = refresh_access_token!
      uri, response = get(endpoint, access_token:)
    end

    [ uri, response ]
  end

  def get(endpoint, access_token:)
    url = endpoint.start_with?("http://", "https://") ? endpoint : "#{@base_url.chomp('/')}/#{endpoint.sub(%r{^/}, '')}"
    uri = URI(url)

    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = (uri.scheme == "https")
    http.open_timeout = 10
    http.read_timeout = 60

    req = Net::HTTP::Get.new(uri.request_uri)
    req["Authorization"] = "Bearer #{access_token}"
    req["Bb-Api-Subscription-Key"] = @subscription_key
    req["Accept"] = "application/json"

    [ uri, http.request(req) ]
  end

  def token_request(form_params)
    uri = URI(@access_token_url)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = (uri.scheme == "https")
    http.open_timeout = 10
    http.read_timeout = 60

    req = Net::HTTP::Post.new(uri.request_uri)
    credentials = Base64.strict_encode64("#{@client_id}:#{@client_secret}")
    req["Authorization"] = "Basic #{credentials}"
    req["Accept"] = "application/json"
    req.set_form_data(form_params)

    res = http.request(req)
    unless res.is_a?(Net::HTTPSuccess)
      raise AuthorizationError, "Blackbaud OAuth token request failed (#{res.code}): #{res.body.to_s.truncate(300)}"
    end

    JSON.parse(res.body)
  end
end
