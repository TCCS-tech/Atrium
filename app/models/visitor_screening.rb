class VisitorScreening
  Result = Data.define(:flagged, :alert_reason, :alert_details, :sex_offender_raw_response) do
    def flagged?
      flagged
    end

    def sex_offender_skipped?
      sex_offender_raw_response["status"] == "skipped"
    end
  end

  def self.run(visitor)
    new(visitor).run
  end

  def initialize(visitor)
    @visitor = visitor
  end

  def run
    # Local blacklist check is NEVER skipped
    blacklist_matches = BlacklistEntry.matching_visitor(
      firstname: @visitor.firstname,
      lastname: @visitor.lastname,
      date_of_birth: @visitor.date_of_birth,
      phone: @visitor.phone
    )

    blacklisted = blacklist_matches.any?
    details = {}

    if blacklisted
      details["blacklist_matches"] = blacklist_matches.map do |entry|
        { "id" => entry.id, "name" => entry.full_name, "notes" => entry.notes }
      end
    end

    if AppSetting.sex_offender_check_enabled?
      registry_result = SexOffenderRegistry.check(
        firstname: @visitor.firstname,
        lastname: @visitor.lastname,
        date_of_birth: @visitor.date_of_birth
      )
      offender_match = registry_result.match?
      raw_response = registry_result.raw_response || {}

      if offender_match
        details["sex_offender_matches"] = registry_result.matches
        details["sex_offender_provider"] = registry_result.provider
      end

      if registry_result.error.present?
        details["sex_offender_error"] = registry_result.error
      end
    else
      offender_match = false
      details["sex_offender_status"] = "skipped"
      raw_response = {
        "status" => "skipped",
        "reason" => "Offenders.io API check disabled by admin in Tools",
        "checked_at" => Time.zone.now.iso8601
      }
    end

    reason = if blacklisted && offender_match
      "both"
    elsif blacklisted
      "blacklist"
    elsif offender_match
      "sex_offender"
    end

    Result.new(
      flagged: reason.present?,
      alert_reason: reason,
      alert_details: details,
      sex_offender_raw_response: raw_response
    )
  end
end
