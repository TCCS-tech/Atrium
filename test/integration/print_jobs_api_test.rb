require "test_helper"

class PrintJobsApiTest < ActionDispatch::IntegrationTest
  setup do
    @visitor = User.create!(
      firstname: "Taylor",
      lastname: "Morgan",
      role: "visitor",
      user_type: "guardian",
      phone: "760-555-7878"
    )
    @visit = Visit.create!(
      visitor: @visitor,
      status: "checked_in",
      location: "elementary",
      checked_in_at: Time.zone.now
    )
  end

  test "claim returns 204 when no job is pending and records agent heartbeat" do
    post "/api/print_jobs/claim", params: {
      location: "elementary",
      hostname: "ELEM-DESK-PC",
      printer_name: "Brother QL-820NWB",
      platform: "windows/amd64",
      version: "1.0.0"
    }, as: :json

    assert_response :no_content

    agent = PrintAgent.find_by(location: "elementary")
    assert_not_nil agent
    assert agent.online?
    assert_equal "ELEM-DESK-PC", agent.hostname
    assert_equal "Brother QL-820NWB", agent.printer_name
  end

  test "claim returns base64 PDF and complete marks job printed" do
    job = PrintJob.enqueue_for_visit!(@visit)

    post "/api/print_jobs/claim", params: { location: "elementary" }, as: :json
    assert_response :success

    body = JSON.parse(response.body)
    assert_equal job.id, body["id"]
    assert_equal "elementary", body["location"]
    pdf_bytes = Base64.decode64(body["pdf_base64"])
    assert pdf_bytes.start_with?("%PDF-")

    post "/api/print_jobs/#{job.id}/complete", params: { status: "printed" }, as: :json
    assert_response :success
    assert job.reload.printed?
    assert_not_nil @visit.reload.badge_printed_at
  end

  test "complete marks job failed with error message" do
    job = PrintJob.enqueue_for_visit!(@visit)

    post "/api/print_jobs/claim", params: { location: "elementary" }, as: :json
    assert_response :success

    post "/api/print_jobs/#{job.id}/complete", params: { status: "failed", error: "Printer offline" }, as: :json
    assert_response :success
    assert job.reload.failed?
    assert_equal "Printer offline", job.error_message
  end

  test "claim rejects invalid location" do
    post "/api/print_jobs/claim", params: { location: "unknown" }, as: :json
    assert_response :bad_request
  end

  test "optional PRINT_AGENT_TOKEN enforces bearer auth when configured" do
    previous = ENV["PRINT_AGENT_TOKEN"]
    ENV["PRINT_AGENT_TOKEN"] = "super-secret-token"

    post "/api/print_jobs/claim", params: { location: "elementary" }, as: :json
    assert_response :unauthorized

    post "/api/print_jobs/claim",
      params: { location: "elementary" },
      headers: { "Authorization" => "Bearer super-secret-token" },
      as: :json
    assert_response :no_content
  ensure
    ENV["PRINT_AGENT_TOKEN"] = previous
  end
end
