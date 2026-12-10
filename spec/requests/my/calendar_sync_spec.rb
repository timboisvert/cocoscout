# frozen_string_literal: true

require "rails_helper"

# Sync my calendar (Tim, 2026-12-10): the screen with its switches, the
# Google connect round trip (which comes back to the address the
# organization's integration registered with Google), disconnecting without
# cutting off an organization in the same Google account, the private link
# other calendars subscribe to, and the places that link to the screen.
RSpec.describe "My::CalendarSync", type: :request, landing: false do
  let(:password) { "Password123!" }
  let(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user).tap { |p| user.update!(default_person: p) } }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", time_zone: "Central Time (US & Canada)") }
  let(:production) { create(:production, organization: org, name: "Rising Stars") }
  let(:showtime) { 5.days.from_now.in_time_zone("Central Time (US & Canada)").change(hour: 19, min: 30) }
  let(:tokens) { { "access_token" => "tok", "refresh_token" => "ref", "expires_at" => 50.minutes.from_now.iso8601 } }

  def calendar = PersonalCalendar.for(user)

  def on_google!(email: "me@example.com")
    calendar.update!(google_status: "connected", tokens: tokens,
                     settings: calendar.settings.merge("calendar_id" => "cal-1", "calendar_name" => "My CocoScout calendar", "account_email" => email))
  end

  def cast!(time = showtime)
    show = create(:show, production: production, date_and_time: time)
    create(:show_person_role_assignment, show: show, role: create(:role, production: production, name: "Magician"), assignable: person)
    show
  end

  before do
    allow(GoogleCalendarApi).to receive_messages(client_id: "client-id", client_secret: "client-secret")
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  describe "the screen" do
    it "offers both ways, every switch, and their next date as it will read" do
      cast!
      get my_calendar_sync_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Sync my calendar", "Connect Google Calendar", "Apple Calendar, Outlook, and others", "Add to my calendar")
      expect(response.body).to include(CGI.escapeHTML("Shows and events I'm in"), "Other dates from my productions", "Auditions", "My role in the title")
      expect(response.body).to include("Rising Stars · Magician")
      expect(response.body).to include("webcal://", calendar.feed_token)
      # One profile and no groups: nothing to choose between.
      expect(response.body).not_to include("Whose dates")
    end

    it "saves a switch the moment it is flipped, and asks for their Google calendar" do
      on_google!
      patch my_calendar_sync_path, params: { kinds: { show: "1", rehearsal: "0", other: "1" }, title: { role: "0", call_time: "1", start_at_call: "1" } }

      expect(response).to redirect_to(my_calendar_sync_path)
      saved = calendar.reload
      expect(saved.kind?("show")).to be(true)
      expect(saved.kind?("rehearsal")).to be(false)
      expect(saved.kind?("other")).to be(true)
      expect(saved.title_part?("role")).to be(false)
      expect(saved.sync_requested_at).to be_present
    end
  end

  describe "connecting Google Calendar" do
    it "comes back to the organization's registered address, makes one calendar, and fills it" do
      post my_connect_calendar_sync_path
      expect(response).to redirect_to(%r{\Ahttps://accounts\.google\.com/o/oauth2/v2/auth\?})
      query = Rack::Utils.parse_query(URI(response.location).query)
      expect(query["scope"]).to eq("openid email https://www.googleapis.com/auth/calendar.app.created")
      expect(query["redirect_uri"]).to eq(manage_google_calendar_callback_url)

      allow(GoogleCalendarApi).to receive(:exchange_code).with("the-code", redirect_uri: manage_google_calendar_callback_url)
        .and_return(tokens.merge("email" => "me@example.com"))
      api = instance_double(GoogleCalendarApi)
      allow(GoogleCalendarApi).to receive(:new).with("tok").and_return(api)
      allow(api).to receive(:create_calendar).and_return({ "id" => "cal-9" })

      expect {
        get manage_google_calendar_callback_path(code: "the-code", state: query["state"])
      }.to have_enqueued_job(PersonalCalendarSyncJob)

      expect(response).to redirect_to(my_calendar_sync_path)
      expect(calendar.reload).to be_on_google
      expect(calendar.calendar_id).to eq("cal-9")
      expect(calendar.account_email).to eq("me@example.com")
    end

    it "leaves a return it did not start to the organization's own callback" do
      get manage_google_calendar_callback_path(code: "the-code", state: "someone-elses")

      expect(response).not_to redirect_to(my_calendar_sync_path)
      expect(calendar.reload).not_to be_on_google
    end
  end

  describe "disconnecting" do
    it "gives Google's permission back and forgets the connection" do
      on_google!
      allow(GoogleCalendarApi).to receive(:revoke)

      delete my_connect_calendar_sync_path

      expect(GoogleCalendarApi).to have_received(:revoke).with("ref")
      expect(calendar.reload).not_to be_on_google
      expect(calendar.refresh_token).to be_nil
    end

    it "keeps the permission when an organization's calendar is in the same Google account" do
      on_google!(email: "boxoffice@example.com")
      org.integrations.create!(provider: "google_calendar", status: "connected", tokens: tokens,
                               settings: { "calendar_id" => "cal-2", "account_email" => "boxoffice@example.com" })
      allow(GoogleCalendarApi).to receive(:revoke)

      delete my_connect_calendar_sync_path

      expect(GoogleCalendarApi).not_to have_received(:revoke)
      expect(calendar.reload).not_to be_on_google
    end
  end

  describe "the private link" do
    it "gives any calendar their dates with no sign-in, and stops when they make a new link" do
      show = cast!
      old = calendar.feed_token
      reset!

      get calendar_feed_path(token: old, format: :ics)
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("text/calendar")
      expect(response.body).to include("BEGIN:VCALENDAR", "X-WR-CALNAME:My CocoScout calendar", "UID:show-#{show.id}@cocoscout.com", "SUMMARY:Rising Stars · Magician")
      expect(calendar.reload.feed_read_at).to be_present

      post handle_signin_path, params: { email_address: user.email_address, password: password }
      post my_new_link_calendar_sync_path
      expect(calendar.reload.feed_token).not_to eq(old)

      get calendar_feed_path(token: old, format: :ics)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "where it is linked from" do
    it "is on Home's calendar, My Shows & Events, a show's page, and the account page" do
      show = cast!

      [ my_dashboard_path, my_shows_path, my_show_path(show), my_courses_path, my_auditions_path, account_path ].each do |path|
        get path
        expect(response).to have_http_status(:ok), "#{path} answered #{response.status}"
        expect(response.body).to include(my_calendar_sync_path), "#{path} has no link to Sync my calendar"
      end
    end

    it "is one line at the foot of an email that gives a date, and of no other" do
      with_date = AppMailer.with(template_key: "cast_notification", to: user.email_address, variables: {}).send_template
      without = AppMailer.with(template_key: "account_deletion_requested", to: user.email_address, variables: {}).send_template

      expect(with_date.html_part.body.to_s).to include("Sync my calendar")
      expect(without.html_part.body.to_s).not_to include("Sync my calendar")
    end
  end
end
