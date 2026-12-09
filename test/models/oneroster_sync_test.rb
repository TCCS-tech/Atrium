require "test_helper"

class OnerosterSyncTest < ActiveSupport::TestCase
  class FakeClient
    def initialize(pages:, fail_on_page: nil)
      @pages = pages
      @fail_on_page = fail_on_page
    end

    def each_user_page(limit: 100)
      @pages.each_with_index do |page_users, idx|
        page_num = idx + 1
        raise "Simulated network failure" if @fail_on_page == page_num

        yield page_users, page_num, @pages.sum(&:size)
      end
    end
  end

  test "syncs users page-by-page, maps fields and agents, and archives removed users" do
    page_1 = [
      {
        "sourcedId" => "usr-2752-5981549",
        "role" => "student",
        "givenName" => "Tressa",
        "familyName" => "Lynch",
        "phone" => "+17605855054",
        "status" => "active",
        "dateLastModified" => "2026-10-13T20:58:41.410Z",
        "agents" => [
          { "sourcedId" => "usr-p-2752-5981605", "type" => "user" },
          { "sourcedId" => "usr-p-2752-5981606", "type" => "user" }
        ]
      }
    ]
    page_2 = [
      {
        "sourcedId" => "usr-p-2752-5981605",
        "role" => "parent",
        "givenName" => "John",
        "familyName" => "Lynch",
        "phone" => "(760) 555-0101",
        "status" => "active",
        "dateLastModified" => "2026-10-13T20:58:41.410Z",
        "agents" => []
      }
    ]

    # Seed an existing user that is no longer in OneRoster
    removed = OnerosterUser.create!(
      source_id: "usr-old-999",
      role: "parent",
      firstname: "Former",
      lastname: "Parent",
      updated_at: 1.day.ago
    )

    result = Oneroster::Sync.perform!(client: FakeClient.new(pages: [ page_1, page_2 ]), page_size: 1)

    assert_equal 2, result[:upserted_count]
    assert_equal 1, result[:archived_count]
    assert_equal 2, result[:pages_processed]

    student = OnerosterUser.find_by!(source_id: "usr-2752-5981549")
    assert_equal "student", student.role
    assert_equal "Tressa", student.firstname
    assert_equal "Lynch", student.lastname
    assert_equal "+17605855054", student.phone
    assert_equal "active", student.status
    assert_equal [ "usr-p-2752-5981605", "usr-p-2752-5981606" ], student.agents
    assert_nil student.archived

    parent = OnerosterUser.find_by!(source_id: "usr-p-2752-5981605")
    assert_equal [ student ], parent.linked_students.to_a
    assert_equal "+17605550101", parent.phone

    assert removed.reload.archived?, "User missing from latest sync should be archived"
  end

  test "does not archive existing users if sync fails mid-stream" do
    existing = OnerosterUser.create!(
      source_id: "usr-safe-1",
      role: "parent",
      firstname: "Safe",
      lastname: "Parent",
      updated_at: 1.day.ago
    )

    failing_client = FakeClient.new(pages: [ [], [] ], fail_on_page: 2)
    assert_raises(RuntimeError) { Oneroster::Sync.perform!(client: failing_client) }

    assert_nil existing.reload.archived, "Partial sync failure must not archive existing active records"
  end
end
