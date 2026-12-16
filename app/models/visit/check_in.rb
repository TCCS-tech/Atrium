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
    blackbaud_students = lookup_blackbaud_students

    if screening.flagged?
      visit = @visitor.visits.create!(
        status: "pending_review",
        location: @location,
        alert_reason: screening.alert_reason,
        alert_details: screening.alert_details,
        sex_offender_raw_response: screening.sex_offender_raw_response,
        blackbaud_students: blackbaud_students
      )
      SecurityAlertNotifier.notify(visit)
      visit
    else
      visit = @visitor.visits.create!(
        status: "checked_in",
        location: @location,
        checked_in_at: Time.zone.now,
        alert_details: screening.alert_details,
        sex_offender_raw_response: screening.sex_offender_raw_response,
        blackbaud_students: blackbaud_students
      )
      BadgePrinter.auto_print(visit)
      visit
    end
  end

  private

  def lookup_blackbaud_students
    return nil unless @visitor.guardian?

    BlackbaudRelation.active_students_for(
      firstname: @visitor.firstname,
      lastname: @visitor.lastname
    )
  end
end
