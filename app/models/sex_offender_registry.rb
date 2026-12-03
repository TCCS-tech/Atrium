require "net/http"
require "json"
require "uri"

class SexOffenderRegistry
  Result = Data.define(:match, :matches, :provider, :raw_response, :error) do
    def match?
      match
    end
  end

  DEMO_TRIGGER_NAMES = %w[offender].freeze
  MOCK_FLAGGED_LASTNAMES = %w[offender alert].freeze

  def self.check(firstname:, lastname:, date_of_birth: nil)
    new.check(firstname:, lastname:, date_of_birth:)
  end

  def check(firstname:, lastname:, date_of_birth: nil)
    if demo_trigger?(firstname:, lastname:)
      return check_demo(firstname:, lastname:, date_of_birth:)
    end

    case adapter_name
    when "offenders_io"
      check_offenders_io(firstname:, lastname:, date_of_birth:)
    else
      check_mock(firstname:, lastname:, date_of_birth:)
    end
  end

  private

  def demo_trigger?(firstname:, lastname:)
    DEMO_TRIGGER_NAMES.include?(firstname.to_s.strip.downcase) ||
      DEMO_TRIGGER_NAMES.include?(lastname.to_s.strip.downcase)
  end

  def check_demo(firstname:, lastname:, date_of_birth:)
    display_first = firstname.to_s.strip.presence || "Demo"
    display_last = lastname.to_s.strip.presence || "Offender"
    full_name = "#{display_first} #{display_last}".strip
    dob_iso = date_of_birth ? "#{date_of_birth.strftime('%Y-%m-%d')}T00:00:00.000Z" : "1985-01-13T00:00:00.000Z"

    demo_record = {
      "name" => full_name,
      "firstName" => display_first,
      "middleName" => nil,
      "lastName" => display_last,
      "sex" => "Male",
      "age" => "41",
      "dob" => dob_iso,
      "dobPrecision" => "exact",
      "additionalDobs" => [],
      "race" => "Synthetic",
      "ethnicity" => "Synthetic",
      "eyeColor" => "Brown",
      "hairColor" => "Black",
      "height" => "5 ft 10 in",
      "weight" => "180 lbs",
      "marks" => "Synthetic demo marker",
      "address" => "320 Safety Test Way",
      "city" => "Vista",
      "state" => "CA",
      "zipcode" => "92081",
      "riskLevel" => "Synthetic Demo Record",
      "crime" => "SYNTHETIC DEMO OFFENSE - NOT REAL REGISTRY DATA",
      "registrationDate" => nil,
      "content" => "Static demonstration record for Atrium training. No external API call was made.",
      "offenderUrl" => "https://offenders.io/testing/67373a56-6837-4be9-8537-3730663738c3/",
      "offenderImageUrl" => "https://assets.offenders.io/images/AI_face_cat.jpg",
      "offenderImageUrlR2" => "https://assets.offenders.io/images/AI_face_cat.jpg",
      "jurisdiction" => "CA",
      "isAbsconder" => false,
      "isPredator" => true,
      "updatedAt" => Time.zone.now.iso8601,
      "createdAt" => Time.zone.now.iso8601,
      "uuid" => "67373a56-6837-4be9-8537-3730663738c3",
      "personUuid" => "63e88064-64e8-41f7-b5e8-838a66e8851d",
      "sources" => [
        {
          "id" => "synthetic-demo",
          "name" => "Atrium Production Demo Data",
          "url" => "https://offenders.io/testing/"
        }
      ]
    }

    raw_response = {
      "demo" => true,
      "provider" => "demo_static",
      "offenders" => [ demo_record ],
      "page" => 1,
      "totalPages" => 1
    }

    matches = [
      {
        "name" => full_name,
        "dob" => dob_iso,
        "state" => "CA",
        "source" => "Atrium Demo (Static)"
      }
    ]

    Result.new(match: true, matches:, provider: "demo_static", raw_response:, error: nil)
  end

  def adapter_name
    return ENV["SEX_OFFENDER_ADAPTER"] if ENV["SEX_OFFENDER_ADAPTER"].present?
    return "offenders_io" if ENV["OFFENDERS_IO_API_KEY"].present?

    "mock"
  end

  def check_mock(firstname:, lastname:, date_of_birth:)
    flagged = MOCK_FLAGGED_LASTNAMES.include?(lastname.to_s.strip.downcase)
    matches = if flagged
      [ {
        "name" => "#{firstname} #{lastname}".strip,
        "firstName" => firstname.to_s.strip,
        "lastName" => lastname.to_s.strip,
        "dob" => date_of_birth&.to_s,
        "source" => "Mock Registry"
      } ]
    else
      []
    end

    raw_response = {
      "provider" => "mock",
      "checked_at" => Time.zone.now.iso8601,
      "query" => {
        "firstName" => firstname.to_s.strip,
        "lastName" => lastname.to_s.strip,
        "dob" => date_of_birth&.to_s
      }.compact,
      "offenders" => matches
    }

    Result.new(match: flagged, matches:, provider: "mock", raw_response:, error: nil)
  end

  def check_offenders_io(firstname:, lastname:, date_of_birth:)
    api_key = ENV["OFFENDERS_IO_API_KEY"]
    if api_key.blank?
      return Result.new(
        match: false,
        matches: [],
        provider: "offenders_io",
        raw_response: { "error" => "Missing OFFENDERS_IO_API_KEY" },
        error: "Missing OFFENDERS_IO_API_KEY"
      )
    end

    uri = URI("https://api.offenders.io/sexoffender")
    params = {
      firstName: firstname.to_s.strip,
      lastName: lastname.to_s.strip,
      key: api_key
    }
    params[:dob] = date_of_birth.strftime("%Y-%m-%d") if date_of_birth.present?
    uri.query = URI.encode_www_form(params)

    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 5
    http.read_timeout = 8

    ApiUsageLog.record!(provider: "offenders_io", endpoint: "/sexoffender")
    response = http.get(uri.request_uri)
    body = JSON.parse(response.body)
    offenders = Array(body["offenders"])

    matches = offenders.first(5).map do |o|
      {
        "name" => o["name"] || "#{o['firstName']} #{o['lastName']}".strip,
        "dob" => o["dob"],
        "state" => o["state"],
        "source" => "Offenders.io"
      }
    end

    Result.new(match: matches.any?, matches:, provider: "offenders_io", raw_response: body, error: nil)
  rescue StandardError => e
    Rails.logger.error("[SexOffenderRegistry] API error: #{e.class} #{e.message}")
    Result.new(
      match: false,
      matches: [],
      provider: "offenders_io",
      raw_response: { "error" => e.message, "exception" => e.class.name },
      error: e.message
    )
  end
end
