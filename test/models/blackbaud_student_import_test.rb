require "test_helper"

class BlackbaudStudentImportTest < ActiveSupport::TestCase
  class FakeClient
    attr_reader :requested_list_id

    def initialize(pages:, fail_on_page: nil)
      @pages = pages
      @fail_on_page = fail_on_page
    end

    def each_advanced_list_page(list_id:, page_size: nil, on_refresh: nil)
      @requested_list_id = list_id
      @pages.each_with_index do |page_rows, idx|
        page_num = idx + 1
        raise "Simulated SKY API timeout" if @fail_on_page == page_num

        yield page_rows, page_num, "https://api.sky.blackbaud.com/school/v1/lists/advanced/#{list_id}?page=#{page_num}"
      end
    end
  end

  test "hardcodes Blackbaud custom list ID and role IDs" do
    assert_equal 85356, Blackbaud::STUDENT_RELATIONS_LIST_ID

    assert_equal 91449, Blackbaud::ROLES[:student]
    assert_equal 91463, Blackbaud::ROLES[:friend]
    assert_equal 91482, Blackbaud::ROLES[:grandparent]
    assert_equal 91451, Blackbaud::ROLES[:parent]
    assert_equal 91450, Blackbaud::ROLES[:teacher]
  end

  test "imports students, relations, and links page-by-page, deduplicates, unarchives returning students, and archives missing ones" do
    page_1 = [
      {
        "Student_UserID" => "5888393",
        "Student_Firstname" => "Arya",
        "Student_Lastname" => "Aclan",
        "Student_GradYear" => "2036",
        "Student_Gender" => "Female",
        "Student_Record_Type" => "Student",
        "Relationship_Student" => "Grandchild",
        "Related_UserID" => "5891369",
        "Related_User_Firstname" => "Sally",
        "Related_User_Lastname" => "Goya",
        "Related_User_Gender" => "Female",
        "Relationship_Related_User" => "Grandparent",
        "Related_NoContact" => "False"
      },
      {
        "Student_UserID" => "5888393",
        "Student_Firstname" => "Arya",
        "Student_Lastname" => "Aclan",
        "Student_GradYear" => "2036",
        "Student_Gender" => "Female",
        "Student_Record_Type" => "Student",
        "Relationship_Student" => "Child",
        "Related_UserID" => "5891370",
        "Related_User_Firstname" => "Restricted",
        "Related_User_Lastname" => "Relative",
        "Related_User_Gender" => "Male",
        "Relationship_Related_User" => "Parent",
        "Related_NoContact" => "True"
      },
      {
        "Student_UserID" => "5888394",
        "Student_Firstname" => "Solo",
        "Student_Lastname" => "Student",
        "Student_GradYear" => "",
        "Related_UserID" => "",
        "Related_User_Firstname" => "",
        "Related_User_Lastname" => "",
        "Relationship_Related_User" => "",
        "Related_NoContact" => ""
      }
    ]

    page_2 = [
      # Arya appears again on page 2 with another relation (cross-page deduplication)
      {
        "Student_UserID" => "5888393",
        "Student_Firstname" => "Arya",
        "Student_Lastname" => "Aclan",
        "Student_GradYear" => "2036",
        "Related_UserID" => "5891371",
        "Related_User_Firstname" => "Maria",
        "Related_User_Lastname" => "Aclan",
        "Relationship_Related_User" => "Parent",
        "Related_NoContact" => "False"
      },
      # Sibling linked to Sally Goya (same relation across multiple students)
      {
        "Student_UserID" => "5888395",
        "Student_Firstname" => "Returning",
        "Student_Lastname" => "Aclan",
        "Student_GradYear" => "2034",
        "Related_UserID" => "5891369",
        "Related_User_Firstname" => "Sally",
        "Related_User_Lastname" => "Goya",
        "Relationship_Related_User" => "Grandparent",
        "Related_NoContact" => "False"
      }
    ]

    returning = BlackbaudStudent.create!(
      bb_id: 5888395,
      firstname: "Old",
      lastname: "Name",
      grad_year: 2033,
      archived: 2.days.ago,
      updated_at: 2.days.ago
    )

    # Stale relation on active student Arya that was removed in Blackbaud
    stale_relation = BlackbaudRelation.create!(
      bb_id: 7777777,
      firstname: "Removed",
      lastname: "Contact",
      updated_at: 2.days.ago
    )
    arya_existing = BlackbaudStudent.create!(
      bb_id: 5888393,
      firstname: "Arya",
      lastname: "Aclan",
      grad_year: 2035,
      updated_at: 2.days.ago
    )
    BlackbaudStudentRelation.create!(
      student_bb_id: arya_existing.bb_id,
      relation_bb_id: stale_relation.bb_id,
      relationship: "Aunt/Uncle",
      no_contact: false,
      updated_at: 2.days.ago
    )

    graduated = BlackbaudStudent.create!(
      bb_id: 9999999,
      firstname: "Graduated",
      lastname: "Senior",
      grad_year: 2026,
      updated_at: 1.day.ago
    )

    client = FakeClient.new(pages: [ page_1, page_2 ])
    result = Blackbaud::StudentImport.perform!(client:)

    assert_equal 85356, client.requested_list_id
    assert_equal 3, result[:upserted_count]
    assert_equal 3, result[:relations_upserted_count]
    assert_equal 4, result[:links_upserted_count]
    assert_equal 1, result[:archived_count]
    assert_equal 1, result[:removed_links_count]
    assert_equal 2, result[:pages_processed]
    assert_equal 5, result[:rows_processed]

    arya = BlackbaudStudent.find_by!(bb_id: 5888393)
    assert_equal "Arya", arya.firstname
    assert_equal "Aclan", arya.lastname
    assert_equal 2036, arya.grad_year
    assert_nil arya.archived
    assert_equal [ 5891369, 5891370, 5891371 ], arya.blackbaud_relations.pluck(:bb_id).sort

    sally = BlackbaudRelation.find_by!(bb_id: 5891369)
    assert_equal "Sally", sally.firstname
    assert_equal "Goya", sally.lastname
    assert_equal [ 5888393, 5888395 ], sally.blackbaud_students.pluck(:bb_id).sort

    # Composite primary key lookup and fields
    sally_arya_link = BlackbaudStudentRelation.find([ 5891369, 5888393 ])
    assert_equal "Grandparent", sally_arya_link.relationship
    assert_equal false, sally_arya_link.no_contact

    restricted_link = BlackbaudStudentRelation.find([ 5891370, 5888393 ])
    assert_equal "Parent", restricted_link.relationship
    assert_equal true, restricted_link.no_contact

    # No-contact relation is added to the blacklist; non-no-contact relations are not
    assert_equal 1, result[:blacklisted_count]
    blacklist_entry = BlacklistEntry.find_by(firstname: "Restricted", lastname: "Relative")
    assert_not_nil blacklist_entry
    assert_equal "Blackbaud Flagged As No Contact", blacklist_entry.notes
    assert_nil BlacklistEntry.find_by(firstname: "Sally", lastname: "Goya")
    assert_nil BlacklistEntry.find_by(firstname: "Maria", lastname: "Aclan")

    # Stale link on Arya removed
    assert_nil BlackbaudStudentRelation.find_by(relation_bb_id: 7777777, student_bb_id: 5888393)

    solo = BlackbaudStudent.find_by!(bb_id: 5888394)
    assert_equal 0, solo.grad_year
    assert_empty solo.blackbaud_relations

    returning.reload
    assert_equal "Returning", returning.firstname
    assert_equal "Aclan", returning.lastname
    assert_equal 2034, returning.grad_year
    assert_nil returning.archived

    assert graduated.reload.archived?, "Student missing from import should be archived"

    status = AppSetting.blackbaud_import_status
    assert_equal "completed", status["status"]
    assert_equal 3, status["upserted_count"]
    assert_equal 3, status["relations_upserted_count"]
    assert_equal 4, status["links_upserted_count"]
    assert_equal 1, status["archived_count"]
    assert_equal 2, status["pages_processed"]
    assert status["logs"].any? { |line| line.include?("Import complete") }
  end

  test "does not duplicate blacklist entries on repeated imports or overwrite existing manual entries" do
    manual = BlacklistEntry.create!(
      firstname: "Already",
      lastname: "Listed",
      notes: "Court order on file"
    )

    page_1 = [
      {
        "Student_UserID" => "1001",
        "Student_Firstname" => "Kid",
        "Student_Lastname" => "One",
        "Student_GradYear" => "2035",
        "Related_UserID" => "2001",
        "Related_User_Firstname" => "Already",
        "Related_User_Lastname" => "Listed",
        "Relationship_Related_User" => "Parent",
        "Related_NoContact" => "True"
      },
      {
        "Student_UserID" => "1002",
        "Student_Firstname" => "Kid",
        "Student_Lastname" => "Two",
        "Student_GradYear" => "2037",
        "Related_UserID" => "2002",
        "Related_User_Firstname" => "New",
        "Related_User_Lastname" => "Restricted",
        "Relationship_Related_User" => "Parent",
        "Related_NoContact" => "True"
      }
    ]
    page_2 = [
      {
        "Student_UserID" => "1003",
        "Student_Firstname" => "Kid",
        "Student_Lastname" => "Three",
        "Student_GradYear" => "2038",
        "Related_UserID" => "2002",
        "Related_User_Firstname" => "New",
        "Related_User_Lastname" => "Restricted",
        "Relationship_Related_User" => "Parent",
        "Related_NoContact" => "True"
      }
    ]

    first_result = Blackbaud::StudentImport.perform!(client: FakeClient.new(pages: [ page_1, page_2 ]))
    assert_equal 1, first_result[:blacklisted_count]
    assert_equal 1, BlacklistEntry.where(firstname: "New", lastname: "Restricted").count
    assert_equal "Blackbaud Flagged As No Contact", BlacklistEntry.find_by!(firstname: "New", lastname: "Restricted").notes
    assert_equal 1, BlacklistEntry.where(firstname: "Already", lastname: "Listed").count
    assert_equal "Court order on file", manual.reload.notes

    second_result = Blackbaud::StudentImport.perform!(client: FakeClient.new(pages: [ page_1, page_2 ]))
    assert_equal 0, second_result[:blacklisted_count]
    assert_equal 1, BlacklistEntry.where(firstname: "New", lastname: "Restricted").count
  end

  test "does not archive existing students or remove links if import fails mid-stream" do
    existing = BlackbaudStudent.create!(
      bb_id: 5000001,
      firstname: "Safe",
      lastname: "Student",
      grad_year: 2032,
      updated_at: 1.day.ago
    )
    relation = BlackbaudRelation.create!(
      bb_id: 6000001,
      firstname: "Safe",
      lastname: "Parent",
      updated_at: 1.day.ago
    )
    BlackbaudStudentRelation.create!(
      student_bb_id: existing.bb_id,
      relation_bb_id: relation.bb_id,
      relationship: "Parent",
      no_contact: false,
      updated_at: 1.day.ago
    )

    failing_client = FakeClient.new(pages: [ [], [] ], fail_on_page: 2)
    assert_raises(RuntimeError) { Blackbaud::StudentImport.perform!(client: failing_client) }

    assert_nil existing.reload.archived, "Partial import failure must not archive existing active records"
    assert BlackbaudStudentRelation.exists?(relation_bb_id: 6000001, student_bb_id: 5000001)

    status = AppSetting.blackbaud_import_status
    assert_equal "failed", status["status"]
    assert_includes status["error"], "Simulated SKY API timeout"
  end

  test "client flattens SKY API advanced list rows and columns" do
    client = Blackbaud::Client.new(client_id: "id", client_secret: "secret", subscription_key: "sub")
    raw_payload = {
      "count" => 1,
      "page" => 1,
      "results" => {
        "rows" => [
          {
            "columns" => [
              { "name" => "Student_UserID", "value" => "5888393" },
              { "name" => "Student_Firstname", "value" => "Arya" },
              { "name" => "Student_Middle" }
            ]
          }
        ]
      }
    }

    assert_equal(
      [ { "Student_UserID" => "5888393", "Student_Firstname" => "Arya", "Student_Middle" => nil } ],
      client.extract_advanced_list_rows(raw_payload)
    )
  end

  test "client paginates SKY API advanced list until empty rows" do
    client = Blackbaud::Client.new(client_id: "id", client_secret: "secret", subscription_key: "sub")
    requested_endpoints = []
    fake_res = Struct.new(:code, :body) do
      def is_a?(klass)
        klass == Net::HTTPSuccess ? code == "200" : super
      end
    end

    client.define_singleton_method(:get_with_auto_refresh) do |endpoint, on_refresh: nil|
      requested_endpoints << endpoint
      payload = case endpoint
      when /page=1/
        { "count" => 1, "page" => 1, "results" => { "rows" => [
          { "columns" => [ { "name" => "Student_UserID", "value" => "1" } ] }
        ] } }
      when /page=2/
        { "count" => 1, "page" => 2, "results" => { "rows" => [
          { "columns" => [ { "name" => "Student_UserID", "value" => "2" } ] }
        ] } }
      else
        { "count" => 0, "page" => 3, "results" => { "rows" => [] } }
      end
      [ URI("https://api.sky.blackbaud.com#{endpoint}"), fake_res.new("200", JSON.generate(payload)) ]
    end

    yielded = []
    client.each_advanced_list_page(list_id: 85356) do |rows, page, _url|
      yielded << [ page, rows ]
    end

    assert_equal [
      "/school/v1/lists/advanced/85356?page=1",
      "/school/v1/lists/advanced/85356?page=2",
      "/school/v1/lists/advanced/85356?page=3"
    ], requested_endpoints
    assert_equal [
      [ 1, [ { "Student_UserID" => "1" } ] ],
      [ 2, [ { "Student_UserID" => "2" } ] ]
    ], yielded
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
