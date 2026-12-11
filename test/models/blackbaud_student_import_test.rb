require "test_helper"

class BlackbaudStudentImportTest < ActiveSupport::TestCase
  class FakeClient
    attr_reader :requested_role_id

    def initialize(pages:, fail_on_page: nil)
      @pages = pages
      @fail_on_page = fail_on_page
    end

    def each_user_page(role_id:, on_refresh: nil)
      @requested_role_id = role_id
      @pages.each_with_index do |page_users, idx|
        page_num = idx + 1
        raise "Simulated SKY API timeout" if @fail_on_page == page_num

        yield page_users, page_num, "https://api.sky.blackbaud.com/school/v1/users?roles=#{role_id}&page=#{page_num}"
      end
    end
  end

  test "hardcodes all Blackbaud role IDs and names" do
    assert_equal 91449, Blackbaud::ROLES[:student]
    assert_equal 91463, Blackbaud::ROLES[:friend]
    assert_equal 91482, Blackbaud::ROLES[:grandparent]
    assert_equal 91451, Blackbaud::ROLES[:parent]
    assert_equal 91450, Blackbaud::ROLES[:teacher]

    assert_equal "student", Blackbaud::ROLE_NAMES[91449]
    assert_equal "friend", Blackbaud::ROLE_NAMES[91463]
    assert_equal "Grandparent", Blackbaud::ROLE_NAMES[91482]
    assert_equal "parent", Blackbaud::ROLE_NAMES[91451]
    assert_equal "teacher", Blackbaud::ROLE_NAMES[91450]
  end

  test "imports students page-by-page, handles missing dob/email, unarchives returning students, and archives missing ones" do
    page_1 = [
      {
        "id" => 5888393,
        "first_name" => "Tressa",
        "last_name" => "Lynch",
        "dob" => "2017-12-28T00:00:00+00:00",
        "email" => "tressa.lynch@tccs.org"
      },
      {
        "id" => 5888394,
        "first_name" => "NoDob",
        "last_name" => "Student",
        "dob" => nil,
        "email" => ""
      }
    ]
    page_2 = [
      {
        "id" => 5888395,
        "first_name" => "Returning",
        "last_name" => "Student",
        "dob" => "2015-04-12T00:00:00+00:00",
        "email" => "returning@tccs.org"
      }
    ]

    returning = BlackbaudStudent.create!(
      bb_id: 5888395,
      firstname: "Old",
      lastname: "Name",
      dob: Date.new(2015, 4, 12),
      email: "old@tccs.org",
      archived: 2.days.ago,
      updated_at: 2.days.ago
    )

    graduated = BlackbaudStudent.create!(
      bb_id: 9999999,
      firstname: "Graduated",
      lastname: "Senior",
      dob: Date.new(2008, 5, 1),
      email: "grad@tccs.org",
      updated_at: 1.day.ago
    )

    client = FakeClient.new(pages: [ page_1, page_2 ])
    result = Blackbaud::StudentImport.perform!(client:)

    assert_equal 91449, client.requested_role_id
    assert_equal 3, result[:upserted_count]
    assert_equal 1, result[:archived_count]
    assert_equal 2, result[:pages_processed]

    tressa = BlackbaudStudent.find_by!(bb_id: 5888393)
    assert_equal "Tressa", tressa.firstname
    assert_equal "Lynch", tressa.lastname
    assert_equal Date.new(2017, 12, 28), tressa.dob
    assert_equal "tressa.lynch@tccs.org", tressa.email
    assert_nil tressa.archived

    no_dob = BlackbaudStudent.find_by!(bb_id: 5888394)
    assert_nil no_dob.dob
    assert_equal "", no_dob.email
    assert_nil no_dob.archived

    returning.reload
    assert_equal "Returning", returning.firstname
    assert_equal "Student", returning.lastname
    assert_nil returning.archived

    assert graduated.reload.archived?, "Student missing from import should be archived"

    status = AppSetting.blackbaud_import_status
    assert_equal "completed", status["status"]
    assert_equal 3, status["upserted_count"]
    assert_equal 1, status["archived_count"]
    assert_equal 2, status["pages_processed"]
    assert status["logs"].any? { |line| line.include?("Import complete") }
  end

  test "does not archive existing students if import fails mid-stream" do
    existing = BlackbaudStudent.create!(
      bb_id: 5000001,
      firstname: "Safe",
      lastname: "Student",
      dob: Date.new(2016, 1, 2),
      email: "safe@tccs.org",
      updated_at: 1.day.ago
    )

    failing_client = FakeClient.new(pages: [ [], [] ], fail_on_page: 2)
    assert_raises(RuntimeError) { Blackbaud::StudentImport.perform!(client: failing_client) }

    assert_nil existing.reload.archived, "Partial import failure must not archive existing active records"

    status = AppSetting.blackbaud_import_status
    assert_equal "failed", status["status"]
    assert_includes status["error"], "Simulated SKY API timeout"
  end

  test "client resolves SKY API next_link missing /school prefix" do
    client = Blackbaud::Client.new(client_id: "id", client_secret: "secret", subscription_key: "sub")
    uri = URI("https://api.sky.blackbaud.com/school/v1/users?roles=91449")

    assert_equal "/school/v1/users/?roles=91449&marker=101",
      client.resolve_next_link(uri, "/v1/users/?roles=91449&marker=101")
    assert_equal "/school/v1/users/?roles=91449&marker=101",
      client.resolve_next_link(uri, "/school/v1/users/?roles=91449&marker=101")
    assert_equal "https://api.sky.blackbaud.com/school/v1/users?marker=101",
      client.resolve_next_link(uri, "https://api.sky.blackbaud.com/school/v1/users?marker=101")
    assert_nil client.resolve_next_link(uri, "")
  end

  test "AppSetting stores, preserves, and clears Blackbaud OAuth tokens" do
    AppSetting.save_blackbaud_tokens!(
      {
        "access_token" => "access-1",
        "refresh_token" => "refresh-1",
        "expires_in" => 3600,
        "environment_id" => "p-env123",
        "environment_name" => "Tri-City Christian School",
        "email" => "admin@tccs.org"
      },
      authorization_code: "auth-code-123"
    )

    assert AppSetting.blackbaud_connected?
    assert_equal "auth-code-123", AppSetting.blackbaud_authorization_code
    assert_equal "access-1", AppSetting.blackbaud_access_token
    assert_equal "refresh-1", AppSetting.blackbaud_refresh_token
    assert_equal "Tri-City Christian School", AppSetting.blackbaud_connection_info[:environment_name]

    # Refresh response without refresh_token preserves the existing refresh_token
    AppSetting.save_blackbaud_tokens!(
      { "access_token" => "access-2", "expires_in" => 3600 }
    )
    assert_equal "access-2", AppSetting.blackbaud_access_token
    assert_equal "refresh-1", AppSetting.blackbaud_refresh_token

    AppSetting.clear_blackbaud_tokens!
    assert_not AppSetting.blackbaud_connected?
    assert_nil AppSetting.blackbaud_access_token
    assert_nil AppSetting.blackbaud_authorization_code
  end
end
