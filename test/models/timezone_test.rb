require "test_helper"

class TimezoneTest < ActiveSupport::TestCase
  test "database and ActiveRecord store timestamps in USA Pacific local time, not UTC" do
    assert_equal "Pacific Time (US & Canada)", Time.zone.name
    assert_equal :local, ActiveRecord.default_timezone

    pg_tz = ActiveRecord::Base.connection.select_value("SHOW timezone")
    assert_equal "America/Los_Angeles", pg_tz

    user = User.create!(firstname: "Pacific", lastname: "Tester")
    raw_created_at = ActiveRecord::Base.connection.select_value(
      "SELECT to_char(created_at, 'YYYY-MM-DD HH24:MI') FROM users WHERE id = #{user.id}"
    )

    assert_equal user.created_at.in_time_zone("America/Los_Angeles").strftime("%Y-%m-%d %H:%M"), raw_created_at
  end
end
