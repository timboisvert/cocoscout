# frozen_string_literal: true

require "rails_helper"

# Superadmin, The Scouting Report: writing an issue with the composer,
# picking who gets it, a test first, sending, and what it did.
RSpec.describe "Superadmin: The Scouting Report", :scouting, type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let!(:superadmin) { create(:user, email_address: User::SUPERADMIN_EMAILS.first, password: password) }
  let(:maria) { runner("Maria Okafor") }
  let(:sam) { runner("Sam Reyes") }
  let!(:pro) { create(:organization, :pro, name: "Stars & Garters", owner: maria) }
  let!(:producer) { create(:organization, name: "The Holly Problem", owner: sam) }

  def sign_in(user)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  before { ActionMailer::Base.deliveries.clear }

  it "is for superadmins only, on every action" do
    email = new_issue
    owner = create(:user, password: password)
    create(:organization, owner: owner)
    sign_in(owner)

    get superadmin_scouting_reports_path
    expect(response).to redirect_to(my_dashboard_path)
    get edit_superadmin_scouting_report_path(email)
    expect(response).to redirect_to(my_dashboard_path)
    patch superadmin_scouting_report_path(email), params: { follower_email: { subject: "Taken over" } }
    expect(response).to redirect_to(my_dashboard_path)
    post superadmin_scouting_report_deliver_path(email)
    expect(response).to redirect_to(my_dashboard_path)
    post superadmin_scouting_report_test_path(email)
    expect(response).to redirect_to(my_dashboard_path)
    expect { post superadmin_scouting_reports_path }.not_to(change { FollowerEmail.count })
    patch superadmin_scouting_report_address_path, params: { postal_address: "1 Elsewhere" }
    expect(ScoutingReport.postal_address).to be_nil
    expect(email.reload.subject).to eq("Newsletters are here")
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  it "asks someone who isn't signed in to sign in" do
    get superadmin_scouting_reports_path
    expect(response).to have_http_status(:redirect)
    expect(response.location).not_to include("/superadmin")
  end

  describe "signed in as a superadmin" do
    before { sign_in(superadmin) }

    it "has a card on the Superadmin home" do
      get superadmin_path
      expect(response.body).to include("The Scouting Report").and include(superadmin_scouting_reports_path)
    end

    it "lists drafts, scheduled, and sent issues, and asks for the mailing address until it is set" do
      new_issue(subject: "A draft in progress")
      new_issue(subject: "Going out Friday").update!(status: "scheduled", scheduled_at: 3.days.from_now)
      new_issue(subject: "Already out").update!(status: "sent", sent_at: 2.days.ago, recipient_count: 14)

      get superadmin_scouting_reports_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("A draft in progress").and include("Going out Friday").and include("Already out")
      expect(response.body).to include("data-needs-address").and include("New issue")

      patch superadmin_scouting_report_address_path, params: { postal_address: "123 Example St\nChicago, IL 60601" }
      expect(response).to redirect_to(superadmin_scouting_reports_path)
      expect(ScoutingReport.postal_address).to eq("123 Example St, Chicago, IL 60601")
      get superadmin_scouting_reports_path
      expect(response.body).not_to include("data-needs-address")
      expect(response.body).to include("123 Example St, Chicago, IL 60601")
    end

    it "starts a new issue with a masthead, a feature, and Also new, in the composer" do
      expect { post superadmin_scouting_reports_path }.to change { FollowerEmail.scouting_reports.count }.by(1)
      email = FollowerEmail.scouting_reports.last
      expect(email.blocks.map { |block| block["type"] }).to eq(%w[masthead feature also_new])
      expect(email.organization).to be_nil
      expect(response).to redirect_to(edit_superadmin_scouting_report_path(email))

      follow_redirect!
      expect(response).to have_http_status(:ok)
      body = response.body
      expect(body).to include('data-controller="email-composer"').and include(superadmin_scouting_report_preview_path(email))
      # Over the preview: a computer and a phone button, a Dark mode switch that starts off, and who it is read as.
      bar = Nokogiri::HTML(body).at_css("[data-preview-bar]")
      expect(bar.css("[data-preview-controls] button[data-email-composer-target='device']").map { |button| [ button["aria-label"], button["aria-pressed"] ] })
        .to eq([ %w[Computer true], %w[Phone false] ])
      expect(bar.at_css("[data-preview-controls] input[type='checkbox'][data-email-composer-target='dark']")["checked"]).to be_nil
      menu = bar.at_css("[data-preview-reader] select[data-email-composer-target='reader']")
      expect(menu["data-action"]).to eq("change->email-composer#reader")
      expect(bar.at_css("[data-preview-reader] label[for='#{menu['id']}']").text).to eq("Read as")
      expect(menu.css("option").map { |option| [ option.text, option["value"], option["data-first"] ] })
        .to include([ "A reader with no organization chosen", "", "" ], [ "Stars & Garters (Pro)", pro.id.to_s, "Maria" ])
      expect(menu.css("option").first.text).to eq("A reader with no organization chosen")
      expect(body).not_to include("Preview as", "As you")
      expect(body).to include("Their organization's plan").and include("Owners only").and include("Has a live contract").and include("Sold tickets on CocoScout")
      expect(body).to include("Sends to").and include("2 people")
      # The Scouting Report's own blocks, plan-only paragraphs, and feature buttons.
      expect(body).to include("Masthead").and include("Also new").and include("Newsletters settings")
      expect(body).to include("Stars &amp; Garters (Pro)").and include("The Holly Problem (Producer)")
      expect(body).to include("A test goes to the superadmins before an issue goes to anyone.")
      expect(body).to include(superadmin.email_address)
    end

    it "saves as it is typed and answers with the audience's count" do
      email = new_issue
      patch superadmin_scouting_report_path(email), as: :json, params: {
        follower_email: { subject: "A penny per email", preheader: "And a ticket page" },
        audience: { who: "owners", plan: "pro", sold_tickets: "" },
        block_order: %w[a b],
        blocks: { "a" => { "type" => "masthead", "issue" => "Issue 2" },
                  "b" => { "type" => "feature", "heading" => "Newsletters", "html" => "<p>Write.</p><script>alert(1)</script>", "label" => "Open it", "feature" => "newsletters", "plan" => "pro" } }
      }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("saved" => true, "count" => 1, "count_words" => "1 person")
      email.reload
      expect(email).to have_attributes(subject: "A penny per email", preheader: "And a ticket page")
      expect(email.targets).to include("who" => "owners", "plan" => "pro")
      expect(email.blocks.map { |block| block["type"] }).to eq(%w[masthead feature])
      expect(email.blocks.last).to include("feature" => "newsletters", "plan" => "pro")
      expect(email.blocks.last["html"]).not_to include("script")
    end

    it "keeps the test it was sent through a save that changes only who it goes to" do
      email = ready_issue
      patch superadmin_scouting_report_path(email), params: { follower_email: { subject: email.subject, preheader: email.preheader }, audience: { plan: "pro" } }
      expect(ScoutingReport.tested?(email.reload)).to be(true)
      expect(email.targets["plan"]).to eq("pro")
    end

    it "previews as a reader with no organization or as one organization's owner, light or dark" do
      email = new_issue
      get superadmin_scouting_report_preview_path(email)
      expect(response.body).to include("here is what is new for your organization").and include("News for CocoScout Producers")
      expect(response.body).not_to include("Only on Pro")

      get superadmin_scouting_report_preview_path(email, follower_id: pro.id, dark: 1)
      expect(response.body).to include("Hi Maria, here is what is new for Stars &amp; Garters").and include("Only on Pro").and include("#111111")
    end

    it "sends a test to the superadmins unless others are named, and says so" do
      email = new_issue
      perform_enqueued_jobs { post superadmin_scouting_report_test_path(email), params: { addresses: "", organization_id: producer.id, note: "Look at the top" } }
      expect(response).to redirect_to(edit_superadmin_scouting_report_path(email))
      expect(flash[:notice]).to eq("A test is on its way to #{superadmin.email_address}.")
      mail = ActionMailer::Base.deliveries.sole
      expect(mail.to).to eq([ superadmin.email_address ])
      expect(html_of(mail)).to include("Hi Sam").and include("Only on Producer").and include("Look at the top")

      post superadmin_scouting_report_test_path(email), params: { addresses: "nope" }
      expect(flash[:alert]).to include("isn't an email address")
    end

    it "shows the send window: who gets it, the names, and what still stops it" do
      email = new_issue
      get edit_superadmin_scouting_report_path(email, review: 1)
      body = response.body
      expect(body).to include('id="send-modal"').and include("See the names").and include("Maria Okafor").and include("Sam Reyes")
      expect(body).to include('data-send-state="blocked"').and include("mailing address first")
      expect(body).not_to include("deliver-form")

      ScoutingReport.postal_address = "123 Example St, Chicago, IL 60601"
      ScoutingReportSender.test!(email, addresses: [ "tester@example.com" ])
      get edit_superadmin_scouting_report_path(email, review: 1)
      expect(response.body).to include('data-send-state="ready"').and include("deliver-form").and include("Send to 2 people").and include("At a set time")
    end

    it "draws the check, with the mailing address and the test in it" do
      email = new_issue
      get superadmin_scouting_report_check_path(email)
      expect(response.body).to include("Enter CocoScout&#39;s mailing address.").and include("Send a test first.").and include('data-check="fix"')

      ready = ready_issue
      get superadmin_scouting_report_check_path(ready)
      expect(response.body).to include("CocoScout&#39;s mailing address is set.").and include("A test of the issue as it is now was sent.")
      expect(response.body).not_to include('data-check="fix"')
    end

    it "refuses to send before a test, then sends, and shows what the issue did" do
      email = new_issue
      ScoutingReport.postal_address = "123 Example St, Chicago, IL 60601"
      post superadmin_scouting_report_deliver_path(email)
      expect(response).to redirect_to(edit_superadmin_scouting_report_path(email, review: 1))
      expect(flash[:alert]).to include("Send a test first")
      expect(email.reload.status).to eq("draft")

      ScoutingReportSender.test!(email, addresses: [ "tester@example.com" ])
      ActionMailer::Base.deliveries.clear
      perform_enqueued_jobs { post superadmin_scouting_report_deliver_path(email) }
      expect(response).to redirect_to(superadmin_scouting_report_path(email))
      expect(email.reload.status).to eq("sent")
      expect(ActionMailer::Base.deliveries.map(&:to).flatten).to contain_exactly(maria.email_address, sam.email_address)

      copy = email.follower_email_deliveries.find_by(user: maria)
      FollowerEmailTracking.clicked!(copy, email.follower_email_links.to_a.find { |link| link.url.include?("o=#{pro.id}") })
      get superadmin_scouting_report_path(email)
      body = response.body
      expect(response).to have_http_status(:ok)
      expect(body).to include("Clicks by link").and include("By organization").and include("Features opened from this issue")
      expect(body).to include("Open Newsletters").and include("Stars &amp; Garters").and include("The Holly Problem").and include("approximate")
      expect(body).to include("1 organization").and include("Read it on the website")

      # A sent issue is no longer edited.
      get edit_superadmin_scouting_report_path(email)
      expect(response).to redirect_to(superadmin_scouting_report_path(email))
      patch superadmin_scouting_report_path(email), params: { follower_email: { subject: "Too late" } }
      expect(email.reload.subject).to eq("Newsletters are here")
    end

    it "schedules an issue for a set time, in Central time, and takes it back" do
      email = ready_issue
      at = (Time.current.in_time_zone("Central Time (US & Canada)") + 2.days).change(hour: 9, min: 0)
      post superadmin_scouting_report_deliver_path(email), params: { when: "later", send_at: at.strftime("%Y-%m-%dT%H:%M") }
      expect(response).to redirect_to(superadmin_scouting_reports_path)
      expect(email.reload.status).to eq("scheduled")
      expect(email.scheduled_at).to be_within(1.second).of(at)

      get superadmin_scouting_report_path(email)
      expect(response.body).to include("set to send on").and include("Back to drafts")
      post superadmin_scouting_report_unschedule_path(email)
      expect(email.reload).to have_attributes(status: "draft", scheduled_at: nil)
    end

    it "keeps a picture for a block, and deletes a draft" do
      email = new_issue
      file = Rack::Test::UploadedFile.new(Rails.root.join("app/assets/images/cocoscout_email.png"), "image/png")
      post superadmin_scouting_report_images_path(email), params: { image: file }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["id"]).to eq(email.images.blobs.first.id)
      post superadmin_scouting_report_images_path(email), params: { image: Rack::Test::UploadedFile.new(Rails.root.join("Gemfile"), "text/plain") }
      expect(response).to have_http_status(:unprocessable_entity)

      delete superadmin_scouting_report_path(email)
      expect(response).to redirect_to(superadmin_scouting_reports_path)
      expect(FollowerEmail.exists?(email.id)).to be(false)
    end
  end
end
