# frozen_string_literal: true

require "rails_helper"

# An audition's own page (1.5.3, Tim 2026-12-19): created from one window,
# with People, Sessions, Form, and Settings down the left.
RSpec.describe "An audition's page", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner, name: "Stars and Garters") }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:production) { create(:production, organization: org, name: "Comic-Tease!") }
  let(:location) { create(:location, organization: org, name: "The Backroom") }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def page = Nokogiri::HTML(response.body)

  describe "the New audition window" do
    it "creates a production's audition, named for it, and opens it" do
      post manage_auditions_path, params: { audition: { name: "", for: production.id, auditions_by: "in_person", video_with_request: "optional" } }

      audition = AuditionCycle.last
      expect(response).to redirect_to(manage_audition_path(audition))
      expect([ audition.production, audition.organization, audition.display_name, audition.video_with_request ]).to eq([ production, org, "Comic-Tease! auditions", "optional" ])
      expect(audition.token).to be_present
    end

    it "creates the organization's own audition, and never asks a video beside one that is the audition" do
      post manage_auditions_path, params: { audition: { name: "Company auditions", for: "organization", auditions_by: "video", video_with_request: "required" } }

      audition = AuditionCycle.last
      expect([ audition.production, audition.organization, audition.name, audition.video_with_request ]).to eq([ nil, org, "Company auditions", "not_asked" ])
    end

    it "refuses a second audition for a production, naming the first" do
      create(:audition_cycle, production: production, active: true)
      expect {
        post manage_auditions_path, params: { audition: { for: production.id, auditions_by: "request" } }
      }.not_to change(AuditionCycle, :count)
      expect(flash[:alert]).to include("Comic-Tease! already has an audition")
    end
  end

  describe "the frame" do
    it "lists People, Sessions, Form, and Settings, with Sessions only when people audition in person" do
      in_person = create(:audition_cycle, production: production, auditions_by: "in_person")
      get manage_audition_path(in_person)
      expect(page.css("[data-audition-sections] > a").map { |a| a.text.squish.sub(/\s*\d+\z/, "") }).to eq(%w[People Sessions Form Settings])
      expect(page.text).to include("Copy the link")

      by_request = create(:audition_cycle, :organizations, organization: org, auditions_by: "request")
      get manage_audition_path(by_request)
      expect(page.css("[data-audition-sections] > a").map { |a| a.text.squish.sub(/\s*\d+\z/, "") }).to eq(%w[People Form Settings])
      get manage_audition_sessions_path(by_request)
      expect(response).to redirect_to(manage_audition_path(by_request))
    end

    it "pauses, opens again, closes, and deletes" do
      audition = create(:audition_cycle, production: production)
      # Preview the form goes to the performer's form (it was an error page).
      get manage_audition_form_preview_path(audition)
      expect(response).to redirect_to(my_submit_audition_request_form_path(token: audition.token, preview: 1))
      patch manage_pause_audition_path(audition)
      expect(audition.reload.paused_at).to be_present
      patch manage_reopen_audition_path(audition)
      expect(audition.reload.paused_at).to be_nil
      patch manage_close_audition_path(audition)
      expect(audition.reload.timeline_status).to eq(:closed)
      # A closed audition frees its production for the next one (review, 2026-12-20).
      post manage_auditions_path, params: { audition: { name: "Round two", for: audition.production_id || "organization", auditions_by: "request" } }
      expect(AuditionCycle.order(:id).last.name).to eq("Round two")
      delete manage_audition_path(audition)
      expect(AuditionCycle.exists?(audition.id)).to be(false)
    end

    it "opens an old address from an email at the production's audition" do
      audition = create(:audition_cycle, production: production, active: true)
      request = create(:audition_request, audition_cycle: audition)
      get "/manage/signups/auditions/#{production.id}/cycles/#{audition.id}/requests/#{request.id}"
      expect(response).to redirect_to(manage_audition_path(audition, person: request.requestable_id))
    end
  end

  describe "Sessions" do
    let!(:audition) { create(:audition_cycle, production: production, auditions_by: "in_person") }
    let(:dana) { create(:person, name: "Dana Morris") }
    let!(:dana_request) { create(:audition_request, audition_cycle: audition, requestable: dana) }

    it "adds a stretch of time split into sessions" do
      post manage_audition_sessions_path(audition),
           params: { date: 1.week.from_now.to_date.iso8601, location_id: location.id, starts: "10:00", ends: "14:00", split: "hours", hours: "2", spots: "8" }

      sessions = audition.audition_sessions.order(:start_at)
      expect(sessions.map { |s| [ s.start_at.strftime("%-l:%M"), s.end_at.strftime("%-l:%M"), s.maximum_auditionees ] }).to eq([ [ "10:00", "12:00", 8 ], [ "12:00", "2:00", 8 ] ])
      expect(flash[:notice]).to eq("2 sessions added.")
    end

    it "shows the chosen session's spots, puts someone in the next spot as not yet sent, moves them, and takes them out" do
      first = create(:audition_session, audition_cycle: audition, location: location, start_at: 1.week.from_now, end_at: 1.week.from_now + 2.hours, maximum_auditionees: 2)
      second = create(:audition_session, audition_cycle: audition, location: location, start_at: 8.days.from_now, end_at: 8.days.from_now + 2.hours)

      get manage_audition_sessions_path(audition, session: first.id)
      expect(page.at_css("[data-session-list]").text).to include("Everyone in person", "Add sessions")
      expect(page.at_css("[data-choose]").text).to include("Choose someone for spot 1", "Dana Morris")

      post manage_audition_session_people_path(audition, first, person_id: dana.id)
      sitting = Audition.find_by!(audition_session: first, auditionable: dana)
      expect(sitting.invited_at).to be_nil
      get manage_audition_sessions_path(audition, session: first.id)
      expect(page.at_css("[data-spot='1']").text).to include("Dana Morris", "Invited, not sent")
      expect(page.at_css("[data-notify-bar]").text).to include("1 invitation is waiting to be sent.")

      sitting.update!(invited_at: 1.hour.ago)
      patch manage_audition_session_person_path(audition, first, dana, to: second.id)
      expect(sitting.reload.audition_session).to eq(second)
      expect(sitting.invited_at).to be_nil

      delete manage_audition_session_person_path(audition, second, dana)
      expect(Audition.exists?(sitting.id)).to be(false)
    end

    it "lists who to choose by yes votes, opens an open spot's list, and puts a person's card in the right column" do
      session = create(:audition_session, audition_cycle: audition, location: location, start_at: 1.week.from_now, end_at: 1.week.from_now + 2.hours, maximum_auditionees: 3)
      audition.update!(voting_enabled: true)
      zed = create(:person, name: "Abe Zed")
      liked = create(:person, name: "Zoe Liked")
      create(:audition_request, audition_cycle: audition, requestable: zed)
      AuditionRequestVote.create!(audition_request: create(:audition_request, audition_cycle: audition, requestable: liked), user: owner, vote: :yes)
      post manage_audition_session_people_path(audition, session, person_id: dana.id)

      get manage_audition_sessions_path(audition, session: session.id)
      expect(page.css("[data-choose] [data-list-find-target='row']").map { |row| row["data-name"] }).to eq([ "Zoe Liked", "Abe Zed" ])
      open_spot = page.at_css("a[data-open-spot]")
      expect(open_spot["href"]).to eq("#{manage_audition_sessions_path(audition, session: session.id)}#choose")
      expect(open_spot.text.squish).to eq("2 Choosing…")
      expect(page.at_css("[data-spot='1'] a[href='#{manage_audition_sessions_path(audition, session: session.id, person: dana.id)}']")).to be_present

      get manage_audition_sessions_path(audition, session: session.id, person: dana.id)
      column = page.at_css("[data-session-card]")
      expect(column.at_css("[data-person-card='#{dana.id}']")).to be_present
      expect(column.text).to include("Choose someone for spot 2")
      expect(page.at_css("[data-choose]")).to be_nil
      expect(page.at_css("a[data-open-spot]").text.squish).to eq("2 Open")
    end

    it "counts someone as Auditioned once a session with no end time is an hour past" do
      session = create(:audition_session, audition_cycle: audition, location: location, start_at: 1.week.from_now, end_at: nil)
      post manage_audition_session_people_path(audition, session, person_id: dana.id)
      expect(AuditionPeople.new(audition).rows.sole.stage).to eq("invited")

      session.update_columns(start_at: 2.hours.ago)
      expect(AuditionPeople.new(audition).rows.sole.stage).to eq("auditioned")
    end

    it "draws Everyone in person as people against sessions" do
      session = create(:audition_session, audition_cycle: audition, location: location, start_at: 1.week.from_now)
      AuditionSessionAvailability.create!(audition_session: session, available_entity: dana, status: :available)

      get manage_audition_sessions_everyone_path(audition)

      grid = page.at_css("[data-everyone-grid]")
      expect(grid.text).to include("Dana Morris", "Can make it")
      post manage_audition_session_people_path(audition, session, person_id: dana.id, from: "everyone")
      expect(response).to redirect_to(manage_audition_sessions_everyone_path(audition))
    end

    it "invites through Notify, one message with the session" do
      dana.update!(user: create(:user))
      session = create(:audition_session, audition_cycle: audition, location: location, start_at: 1.week.from_now.change(hour: 10))
      sitting = Audition.create!(audition_session: session, audition_request: dana_request, auditionable: dana)

      post manage_audition_notify_path(audition), params: { keys: [ "invitation:#{sitting.id}" ] }

      expect(sitting.reload.invited_at).to be_present
      expect(Notification.where(user: dana.user).last.body).to include("10:00 AM", "The Backroom")
    end
  end

  describe "Form and Settings" do
    let!(:audition) { create(:audition_cycle, production: production, auditions_by: "request") }

    it "adds, moves, and deletes questions" do
      post manage_audition_form_questions_path(audition), params: { question: { text: "What do you do?", question_type: "text", required: "1" } }
      post manage_audition_form_questions_path(audition), params: { question: { text: "Anything else?", question_type: "text" } }
      second = audition.questions.find_by!(text: "Anything else?")

      post manage_audition_form_question_order_path(audition, question_id: second.id, by: -1)
      expect(audition.questions.order(:position).pluck(:text)).to eq([ "Anything else?", "What do you do?" ])

      get manage_audition_form_path(audition)
      expect(page.at_css("[data-form-questions]").text).to include("Anything else?", "What do you do?")

      delete manage_audition_form_question_path(audition, second)
      expect(audition.questions.pluck(:text)).to eq([ "What do you do?" ])
    end

    it "lists What do you do? as a built-in question, with its list, and turns it off" do
      get manage_audition_form_path(audition)
      row = page.at_css("[data-question='what-they-do']")
      expect(row.text.squish).to include("What do you do?", "Built in. They choose from your What they do list: Acting, Aerial")
      expect(row.at_css("input[type=checkbox][checked]")).to be_present
      expect(row.at_css("button[data-labels-sheet-url-param='#{manage_casting_labels_path}']").text.squish).to eq("Change the list")

      patch manage_audition_form_path(audition), params: { audition: { ask_what_they_do: "0" } }
      expect(audition.reload.ask_what_they_do).to be(false)
      get manage_audition_form_path(audition)
      expect(page.at_css("[data-question='what-they-do']").text.squish).to include("Not asked.")
    end

    it "changes how people audition before any request, and only between request and in person after" do
      patch manage_update_audition_settings_path(audition, "how"), params: { audition: { auditions_by: "video" } }
      expect(audition.reload.auditions_by).to eq("video")
      audition.update!(auditions_by: "request")

      create(:audition_request, audition_cycle: audition)
      patch manage_update_audition_settings_path(audition, "how"), params: { audition: { auditions_by: "video" } }
      expect(audition.reload.auditions_by).to eq("request")
      patch manage_update_audition_settings_path(audition, "how"), params: { audition: { auditions_by: "in_person" } }
      expect(audition.reload.auditions_by).to eq("in_person")
    end

    it "chooses who reviews" do
      reviewer = create(:person, name: "Rae Viewer").tap { |p| org.people << p }
      patch manage_update_audition_settings_path(audition, "reviewing"),
            params: { audition: { reviewer_access_type: "specific", voting_enabled: "1" }, reviewer_person_ids: [ reviewer.id ] }
      expect(audition.reload.reviewer_people).to eq([ reviewer ])

      get manage_audition_settings_path(audition, "reviewing")
      expect(page.at_css("[data-settings-list]").text).to include("Dates and link", "How people audition", "Reviewing", "Emails", "Delete this audition")
    end
  end
end
