class VisitorScreening
  Result = Data.define(:flagged, :alert_reason, :alert_details, :sex_offender_raw_response) do
    def flagged?
      flagged
    end
  end

  def self.run(visitor)
    new(visitor).run
  end

  def initialize(visitor)
    @visitor = visitor
  end

  def run
    blacklist_matches = BlacklistEntry.matching_visitor(
      firstname: @visitor.firstname,
      lastname: @visitor.lastname,
      date_of_birth: @visitor.date_of_birth,
      phone: @visitor.phone
    )

    registry_result = SexOffenderRegistry.check(
      firstname: @visitor.firstname,
      lastname: @visitor.lastname,
      date_of_birth: @visitor.date_of_birth
    )

    blacklisted = blacklist_matches.any?
    offender_match = registry_result.match?

    reason = if blacklisted && offender_match
      "both"
    elsif blacklisted
      "blacklist"
    elsif offender_match
      "sex_offender"
    end

    details = {}
    if blacklisted
      details["blacklist_matches"] = blacklist_matches.map do |entry|
        { "id" => entry.id, "name" => entry.full_name, "notes" => entry.notes }
      end
    end

    if offender_match
      details["sex_offender_matches"] = registry_result.matches
      details["sex_offender_provider"] = registry_result.provider
    end

    if registry_result.error.present?
      details["sex_offender_error"] = registry_result.error
    end

    Result.new(
      flagged: reason.present?,
      alert_reason: reason,
      alert_details: details,
      sex_offender_raw_response: registry_result.raw_response || {}
    )
  end
end
