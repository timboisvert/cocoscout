# frozen_string_literal: true

require "rails_helper"

# The Scouting Report on the website and around a reader's copy: the page
# of past issues, the link that stops it, the button that opens a feature
# in the reader's own organization, the switch in notification settings,
# and what the mail service says happened to a copy.
RSpec.describe "The Scouting Report", :scouting, type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:maria) { runner("Maria Okafor") }
  let(:sam) { runner("Sam Reyes") }
  let!(:pro) { create(:organization, :pro, name: "Stars & Garters", owner: maria) }
  let!(:producer) { create(:organization, name: "The Holly Problem", owner: sam) }
  let(:superadmin) { create(:user, email_address: User::SUPERADMIN_EMAILS.first) }
  let(:sent) do
    ready_issue.tap do |issue|
      ScoutingReportSender.send!(issue.reload, superadmin)
      ScoutingReportSendJob.perform_now(issue.id)
      issue.reload
    end
  end

  def sign_in(user)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  describe "the website" do
    it "lists every sent issue, newest first, to anyone, and never a draft" do
      get scouting_report_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("The first issue is on its way.")

      older = new_issue(subject: "The ticket page")
      older.update!(status: "sent", sent_at: 30.days.ago)
      new_issue(subject: "Still a draft")
      sent
      get scouting_report_path
      body = response.body
      expect(body).to include("News for CocoScout Producers").and include("Newsletters are here").and include("The ticket page")
      expect(body).not_to include("Still a draft")
      expect(body.index("Newsletters are here")).to be < body.index("The ticket page")
      expect(body).not_to match(/\bAI\b/)
    end

    it "shows one issue as a reader with no organization gets it, with nothing counted" do
      get ScoutingReport.issue_path(sent)
      expect(response).to have_http_status(:ok)
      body = response.body
      expect(body).to include("Newsletters are here").and include("Hi there, here is what is new for your organization and your followers.")
      expect(body).to include("A penny per email").and include("/scouting-report/open/newsletters")
      expect(body).not_to include("Only on Pro")
      expect(body).not_to include("/e/c/")
      expect(body).not_to include("/scouting-report/stop/")
    end

    it "keeps one address per issue and has no page for a draft" do
      get "/scouting-report/#{sent.id}-an-older-title"
      expect(response).to redirect_to(ScoutingReport.issue_path(sent))
      expect(response).to have_http_status(:moved_permanently)

      draft = new_issue(subject: "Not out yet")
      get "/scouting-report/#{draft.id}-not-out-yet"
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "the link that stops it" do
    let(:token) { ScoutingReport.stop_token(maria) }

    it "shows a page with one button, and fetching it stops nothing" do
      get scouting_report_stop_path(token: token)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Stop getting The Scouting Report?").and include('data-stop-state="ask"').and include(maria.email_address)
      expect(maria.reload.scouting_report_stopped_at).to be_nil
    end

    it "stops it on a press, and offers to turn it back on" do
      post scouting_report_stop_path(token: token)
      expect(response).to redirect_to(scouting_report_stop_path(token: token, done: 1))
      expect(maria.reload.scouting_report_stopped_at).to be_present
      follow_redirect!
      expect(response.body).to include("You won&#39;t get The Scouting Report anymore.").and include("Turn it back on")

      post scouting_report_back_on_path(token: token)
      expect(maria.reload.scouting_report_stopped_at).to be_nil
      follow_redirect!
      expect(response.body).to include("The Scouting Report is back on.")
    end

    it "takes a mail app's one-click unsubscribe with no session and no forgery token" do
      ActionController::Base.allow_forgery_protection = true
      post scouting_report_stop_path(token: token), params: { "List-Unsubscribe" => "One-Click" }
      expect(response).to have_http_status(:ok)
      expect(response.body).to be_blank
      expect(maria.reload.scouting_report_stopped_at).to be_present
    ensure
      ActionController::Base.allow_forgery_protection = false
    end

    it "has nothing behind a made-up link" do
      get scouting_report_stop_path(token: "made-up")
      expect(response).to have_http_status(:not_found)
      post scouting_report_stop_path(token: "#{token}x")
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "the button that opens a feature" do
    before { [ maria, sam ].each { |user| user.update!(password: password) } }

    it "asks a reader who isn't signed in to sign in, then comes back and opens it" do
      get scouting_report_open_path(feature: "newsletters", o: pro.id)
      expect(response).to have_http_status(:redirect)
      expect(response.location).not_to include("/manage")
      expect(session[:return_to_after_authenticating]).to end_with("/scouting-report/open/newsletters?o=#{pro.id}")
    end

    it "switches the reader to the organization their copy was written for and opens the feature there" do
      create(:organization_role, :manager, user: maria, organization: producer)
      sign_in(maria)
      get scouting_report_open_path(feature: "newsletters", o: producer.id)
      expect(response).to redirect_to("/manage/newsletters")
      expect(session[:current_organization_id][maria.id.to_s]).to eq(producer.id)

      get scouting_report_open_path(feature: "ticketing", o: pro.id)
      expect(response).to redirect_to("/manage/ticketing")
      expect(session[:current_organization_id][maria.id.to_s]).to eq(pro.id)
    end

    it "never opens an organization the reader doesn't manage" do
      create(:organization_role, user: sam, organization: pro)
      sign_in(sam)
      get scouting_report_open_path(feature: "newsletters", o: pro.id)
      expect(response).to redirect_to(my_dashboard_path)
      expect(flash[:alert]).to include("doesn't manage")
      # Anyone signed in could try any organization's number: its name is never said.
      expect(flash[:alert]).not_to include("Stars & Garters")
      expect(session[:current_organization_id]&.dig(sam.id.to_s)).not_to eq(pro.id)
    end

    it "opens the feature where the reader is working when the button names no organization, and goes nowhere odd for a made-up feature" do
      sign_in(maria)
      get scouting_report_open_path(feature: "contracts")
      expect(response).to redirect_to("/manage/contracts")
      get "/scouting-report/open/elsewhere"
      expect(response).to redirect_to(scouting_report_path)
    end
  end

  describe "a reader's copy, from the inbox to their organization" do
    before { maria.update!(password: password) }

    it "counts the click on a feature button, sends the reader on, and opens the feature in the organization the copy was written for" do
      sent
      mail = ActionMailer::Base.deliveries.reverse.find { |message| message.to == [ maria.email_address ] }
      link = sent.follower_email_links.to_a.find { |row| row.url.include?("/scouting-report/open/newsletters?o=#{pro.id}") }
      counted = "/e/c/#{FollowerEmailTracking.token_for(sent.follower_email_deliveries.find_by(user: maria).id)}/#{link.id}"
      expect(html_of(mail)).to include(counted)

      get counted
      expect(response).to redirect_to(link.url)
      expect(sent.follower_email_deliveries.find_by(user: maria).clicked_at).to be_present
      expect(ScoutingReportStats.new(sent).feature_organizations).to eq(1)

      create(:organization_role, user: maria, organization: pro, company_role: "manager")
      sign_in(maria)
      get URI.parse(link.url).request_uri
      expect(response).to redirect_to("/manage/newsletters")
      follow_redirect!
      expect(response).to have_http_status(:ok)
    end

    it "shows the reader a notification that the issue is out, which opens the issue's page" do
      perform_enqueued_jobs { sent }
      sign_in(maria)
      get notifications_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("The Scouting Report: Newsletters are here")

      notice = maria.notifications.find_by(kind: "scouting_report_out")
      expect(notice.path).to eq(ScoutingReport.issue_path(sent))
      get notice.path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("A penny per email")
    end
  end

  describe "notification settings" do
    before { [ maria ].each { |user| user.update!(password: password) } }

    it "has a switch for someone who runs an organization, on by default, that stops and starts the email" do
      sign_in(maria)
      get account_notifications_path
      expect(response.body).to include("data-scouting-report-switch").and include("News from CocoScout about new features.")
      expect(response.body).to match(/name="scouting_report"[^>]*checked|checked[^>]*name="scouting_report"/)

      patch account_notifications_path, params: { scouting_report: "0", push: { scouting_report: "0" } }
      expect(maria.reload.scouting_report_stopped_at).to be_present
      expect(maria.notification_push?("scouting_report")).to be(false)
      expect(ScoutingReportAudience.new(new_issue).readers.map(&:user)).not_to include(maria)

      patch account_notifications_path, params: { scouting_report: "1" }
      expect(maria.reload.scouting_report_stopped_at).to be_nil

      # A form that doesn't carry the switch leaves it alone.
      maria.update!(scouting_report_stopped_at: Time.current)
      patch account_notifications_path, params: { push: { casting: "1" } }
      expect(maria.reload.scouting_report_stopped_at).to be_present
    end

    it "shows no switch to someone who runs no organization" do
      performer = create(:user, password: password)
      create(:person, user: performer, name: "Pat Performer", email: performer.email_address)
      sign_in(performer)
      get account_notifications_path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("data-scouting-report-switch")
    end
  end

  describe "what the mail service says about a copy" do
    let(:key) { "whsec-test" }

    before { allow(ENV).to receive(:[]).and_call_original; allow(ENV).to receive(:[]).with("MAILGUN_WEBHOOK_SIGNING_KEY").and_return(key) }

    def signed(event_data)
      timestamp = Time.current.to_i.to_s
      token = SecureRandom.hex(16)
      { signature: { timestamp: timestamp, token: token, signature: OpenSSL::HMAC.hexdigest("SHA256", key, "#{timestamp}#{token}") },
        "event-data": event_data }
    end

    def copy(user) = sent.follower_email_deliveries.find_by(user: user)

    it "marks a copy delivered" do
      post mailgun_webhook_path, params: signed({ id: "s1", event: "delivered", recipient: maria.email_address, "user-variables": { delivery_id: copy(maria).id.to_s } }), as: :json
      expect(response).to have_http_status(:ok)
      expect(copy(maria).reload.status).to eq("delivered")
    end

    it "takes a bounce on a copy with no follower and no organization's rates to check" do
      expect(NewsletterGuards).not_to receive(:check_rates!)
      post mailgun_webhook_path, params: signed({ id: "s2", event: "failed", severity: "permanent", recipient: sam.email_address,
                                                  "user-variables": { delivery_id: copy(sam).id.to_s } }), as: :json
      expect(response).to have_http_status(:ok)
      expect(copy(sam).reload.status).to eq("bounced")
      expect(EmailSuppression.suppressed?(sam.email_address)).to be(true)
      expect(ScoutingReportAudience.new(new_issue).readers.map(&:user)).not_to include(sam)
    end

    it "stops the report for a reader who marks it as spam or unsubscribes in their mail app" do
      expect(NewsletterGuards).not_to receive(:check_rates!)
      post mailgun_webhook_path, params: signed({ id: "s3", event: "complained", recipient: maria.email_address, "user-variables": { delivery_id: copy(maria).id.to_s } }), as: :json
      expect(response).to have_http_status(:ok)
      expect(copy(maria).reload.status).to eq("complained")
      expect(maria.reload.scouting_report_stopped_at).to be_present

      post mailgun_webhook_path, params: signed({ id: "s4", event: "unsubscribed", recipient: sam.email_address, "user-variables": { delivery_id: copy(sam).id.to_s } }), as: :json
      expect(response).to have_http_status(:ok)
      expect(sam.reload.scouting_report_stopped_at).to be_present
    end
  end
end
