class Visit::CheckIn
  def self.perform!(visitor, location: nil)
    new(visitor, location:).perform!
  end

  def initialize(visitor, location: nil)
    @visitor = visitor
    @location = location.to_s.strip.downcase.presence
    @location = nil unless Visit::LOCATIONS.include?(@location)
  end

  def perform!
    screening = VisitorScreening.run(@visitor)
    oneroster_children = lookup_oneroster_children

    if screening.flagged?
      visit = @visitor.visits.create!(
        status: "pending_review",
        location: @location,
        alert_reason: screening.alert_reason,
        alert_details: screening.alert_details,
        sex_offender_raw_response: screening.sex_offender_raw_response,
        oneroster_children: oneroster_children
      )
      SecurityAlertNotifier.notify(visit)
      visit
    else
      @visitor.visits.create!(
        status: "checked_in",
        location: @location,
        checked_in_at: Time.zone.now,
        alert_details: screening.alert_details,
        sex_offender_raw_response: screening.sex_offender_raw_response,
        oneroster_children: oneroster_children
      )
    end
  end

  private

  def lookup_oneroster_children
    return nil unless @visitor.guardian?

    OnerosterUser.children_firstnames_for_parent(
      firstname: @visitor.firstname,
      lastname: @visitor.lastname
    )
  end
end
