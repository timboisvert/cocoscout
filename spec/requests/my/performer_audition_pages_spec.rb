# frozen_string_literal: true

require "rails_helper"

# The performer's side of auditions in 1.5.3 (Tim's drawings P-audition and
# P-my-auditions): the request form in the public pages' frame, the ways
# people audition, the manager's preview, and My Auditions read from
# AuditionDecision, shown only once Notify has told them.
RSpec.describe "A performer's audition pages", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, owner: owner, name: "Stars and Garters") }
  let(:production) { create(:production, organization: org, name: "Comic-Tease!") }
  let(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user, name: "Maya Chen", email: user.email_address).tap { |p| user.update!(default_person: p) } }

  def sign_in(who)
    post handle_signin_path, params: { email_address: who.email_address, password: password }
  end

  def cycle_for(way, **options)
    create(:audition_cycle, production: production, auditions_by: way, form_reviewed: true, resume_required: false,
                            token: SecureRandom.alphanumeric(10).upcase, **options)
  end

  before { create(:profile_headshot, :with_image, profileable: person) }

  it "draws the form in the public pages' frame, with the organization's name over it and no sidebar" do
    cycle = cycle_for("request")
    sign_in(user)
    get my_submit_audition_request_form_path(token: cycle.token)
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-public-form-footer]").text).to include("Stars and Garters", "Powered by CocoScout")
    expect(response.body).to include("Send an audition request", "Requesting as", "Maya Chen")
  end

  it "asks for the video link when the audition is by video" do
    cycle = cycle_for("video")
    sign_in(user)
    post my_submit_submit_audition_request_form_path(token: cycle.token), params: { requestable_id: person.id }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("Please add the link to your video.")

    post my_submit_submit_audition_request_form_path(token: cycle.token),
         params: { requestable_id: person.id, audition_request: { video_url: "https://youtu.be/abc" } }
    expect(response).to redirect_to(my_submit_audition_request_success_path(token: cycle.token))
    expect(cycle.audition_requests.sole.video_url).to eq("https://youtu.be/abc")
  end

  # "What do you do?" adds to what the team set, and goes when the team
  # turns it off on Form (Tim, 2026-12-19).
  it "adds what they say they do to their labels, taking none away, and asks only while it is on" do
    cycle = cycle_for("request")
    org.people << person
    CastingLabels.new(org).set!(person, does: [ "Magic" ])
    sign_in(user)

    get my_submit_audition_request_form_path(token: cycle.token)
    page = Nokogiri::HTML(response.body)
    expect(page.css("[data-what-they-do] input[checked]").map { |box| box["value"] }).to eq([ "Magic" ])

    post my_submit_submit_audition_request_form_path(token: cycle.token), params: { requestable_id: person.id, does_given: "1", does: [ "Host" ] }
    expect(response).to redirect_to(my_submit_audition_request_success_path(token: cycle.token))
    expect(CastingLabels.new(org).names_by_person([ person.id ], CastingLabel::DOES)[person.id]).to contain_exactly("Magic", "Host")

    cycle.update!(ask_what_they_do: false)
    get my_submit_audition_request_form_path(token: cycle.token)
    expect(Nokogiri::HTML(response.body).at_css("[data-what-they-do]")).to be_nil
  end

  it "keeps how someone chose to audition, and the sessions they can make" do
    cycle = cycle_for("choice")
    sessions = 2.times.map { |i| create(:audition_session, audition_cycle: cycle, start_at: (i + 3).days.from_now.change(hour: 18)) }
    sign_in(user)
    post my_submit_submit_audition_request_form_path(token: cycle.token),
         params: { requestable_id: person.id, audition_request: { auditioning_by: "in_person" }, sessions_given: "1", session_ids: [ sessions.first.id ] }
    expect(response).to redirect_to(my_submit_audition_request_success_path(token: cycle.token))
    expect(cycle.audition_requests.sole.auditioning_by).to eq("in_person")
    expect(AuditionSessionAvailability.find_by(available_entity: person, audition_session: sessions.first).status).to eq("available")
  end

  it "asks which sessions they can make only while the audition's Form says to, and a new audition's does" do
    cycle = cycle_for("in_person")
    expect(cycle.include_audition_availability_section).to be(true)
    create(:audition_session, audition_cycle: cycle, start_at: 3.days.from_now.change(hour: 18))
    sign_in(user)

    get my_submit_audition_request_form_path(token: cycle.token)
    expect(response.body).to include("Which sessions can you make?")

    cycle.update!(include_audition_availability_section: false, require_all_audition_availability: true)
    get my_submit_audition_request_form_path(token: cycle.token)
    expect(response.body).not_to include("Which sessions can you make?")
    post my_submit_submit_audition_request_form_path(token: cycle.token), params: { requestable_id: person.id }
    expect(response).to redirect_to(my_submit_audition_request_success_path(token: cycle.token))
  end

  it "requires a headshot and a résumé together, only while the Form's box is ticked" do
    person.profile_headshots.destroy_all
    sign_in(user)

    cycle = cycle_for("request", resume_required: true)
    post my_submit_submit_audition_request_form_path(token: cycle.token), params: { requestable_id: person.id }
    expect(cycle.audition_requests).to be_empty

    cycle.update!(resume_required: false)
    post my_submit_submit_audition_request_form_path(token: cycle.token), params: { requestable_id: person.id }
    expect(response).to redirect_to(my_submit_audition_request_success_path(token: cycle.token))
  end

  it "books a session someone chooses, with a request beside it, so the team's Notify never invites them again" do
    cycle = cycle_for("self_booked")
    session = create(:audition_session, audition_cycle: cycle, start_at: 3.days.from_now.change(hour: 18), maximum_auditionees: 2)
    sign_in(user)
    post my_submit_submit_audition_request_form_path(token: cycle.token), params: { requestable_id: person.id, audition_session_id: session.id }
    expect(response).to redirect_to(my_submit_audition_request_success_path(token: cycle.token))
    audition = Audition.find_by!(auditionable: person, audition_session: session)
    expect(audition.audition_request).to eq(cycle.audition_requests.sole)
    expect(audition.accepted_at).to be_present
    expect(audition.invited_at).to be_present if audition.has_attribute?(:invited_at)
  end

  it "takes a request for an organization's own audition, with no dates to answer" do
    cycle = create(:audition_cycle, :organizations, organization: org, auditions_by: "request", form_reviewed: true,
                                                    resume_required: false, token: "ORGAUDITION1")
    sign_in(user)
    get my_submit_audition_request_form_path(token: cycle.token)
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("When can you perform?")
    post my_submit_submit_audition_request_form_path(token: cycle.token), params: { requestable_id: person.id }
    expect(response).to redirect_to(my_submit_audition_request_success_path(token: cycle.token))
  end

  describe "the manager's preview" do
    let(:cycle) { cycle_for("video", opens_at: 2.weeks.ago, closes_at: 1.week.ago) }

    it "shows a closed audition's form to its team, with nothing sent" do
      sign_in(owner)
      get my_submit_audition_request_form_path(token: cycle.token, preview: 1)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("This is a preview. Nothing you enter is sent.")
      expect(Nokogiri::HTML(response.body).at_css("[data-public-form-submit] button[type=submit]")["disabled"]).to be_present
      expect {
        post my_submit_submit_audition_request_form_path(token: cycle.token), params: { preview: "1", audition_request: { video_url: "https://youtu.be/x" } }
      }.not_to change(AuditionRequest, :count)
    end

    it "means nothing to anyone else" do
      sign_in(user)
      get my_submit_audition_request_form_path(token: cycle.token, preview: 1)
      expect(response).to redirect_to(my_submit_audition_request_inactive_path(token: cycle.token))
    end
  end

  describe "My Auditions" do
    let(:cycle) { cycle_for("in_person", finalize_audition_invitations: true) }
    let(:session) { create(:audition_session, audition_cycle: cycle, start_at: 4.days.from_now.change(hour: 18)) }
    let!(:request) { AuditionRequest.create!(audition_cycle: cycle, requestable: person) }

    it "lists an invitation waiting on them, and takes their answer" do
      # Notify sent the invitation: a place nobody was told of isn't listed.
      audition = Audition.create!(auditionable: person, audition_session: session, audition_request: request, invited_at: Time.current)
      sign_in(user)
      get my_auditions_path
      expect(response.body).to include("Coming up and recent", "Comic-Tease!", "Waiting on you", "I&#39;ll be there", "Can&#39;t make it")

      post my_accept_audition_path(audition)
      expect(response).to redirect_to(my_auditions_path)
      expect(audition.reload).to be_accepted
      get my_auditions_path
      expect(response.body).to include("Confirmed")
    end

    it "shows what was decided only once they've been notified of it" do
      decision = AuditionDecision.create!(audition_cycle: cycle, person: person, outcome: "not_this_time")
      sign_in(user)
      get my_auditions_path
      expect(response.body).to include("Received")
      expect(response.body).not_to include("Not this time")

      decision.update!(notified_at: Time.current)
      get my_auditions_path
      expect(response.body).to include("Decided", "Not this time. Thank you for auditioning.")
    end
  end

  # Tim, 2026-12-19: "Yes, let them cancel."
  describe "canceling a session they chose" do
    let(:cycle) { cycle_for("self_booked", allow_slot_changes: true) }
    let(:session) { create(:audition_session, audition_cycle: cycle, start_at: 3.days.from_now.change(hour: 18), maximum_auditionees: 1) }
    let!(:request) { AuditionRequest.create!(audition_cycle: cycle, requestable: person) }
    let!(:audition) do
      Audition.create!(auditionable: person, audition_session: session, audition_request: request,
                       accepted_at: Time.current, invited_at: Time.current)
    end

    it "offers it on My Auditions with a window, frees the place, and keeps the request" do
      sign_in(user)
      get my_auditions_path
      page = Nokogiri::HTML(response.body)
      expect(page.css("[data-my-audition-row='audition']").text).to include("Booked")
      expect(response.body).to include("Cancel my session", "Cancel your session?", "Your audition request stays")

      post my_cancel_audition_path(audition)
      expect(response).to redirect_to(my_auditions_path)
      expect(Audition.exists?(audition.id)).to be(false)
      expect(request.reload).to be_persisted
      expect(session.auditions.count).to eq(0)

      notice = owner.notifications.find_by!(kind: "audition_session_canceled")
      expect(notice.title).to include("Maya Chen canceled their", "audition on", "Their place is open again")
      expect(notice.path).to eq(manage_audition_sessions_path(cycle))
      expect(user.notifications.where(kind: "audition_session_canceled")).to be_empty

      get my_auditions_path
      expect(response.body).to include("Your session is canceled")
      expect(Nokogiri::HTML(response.body).css("[data-my-audition-row='request']")).to be_present
    end

    it "isn't offered once the session has started, and the action refuses it" do
      session.update!(start_at: 1.hour.ago)
      sign_in(user)
      get my_auditions_path
      expect(response.body).not_to include("Cancel my session")
      post my_cancel_audition_path(audition)
      expect(Audition.exists?(audition.id)).to be(true)
    end

    it "isn't offered for a time the team invited them to" do
      cycle.update!(auditions_by: "in_person", finalize_audition_invitations: true)
      sign_in(user)
      get my_auditions_path
      expect(response.body).not_to include("Cancel my session")
      post my_cancel_audition_path(audition)
      expect(Audition.exists?(audition.id)).to be(true)
    end

    it "tells the owner and managers of the organization's own audition" do
      org_cycle = create(:audition_cycle, :organizations, organization: org, auditions_by: "self_booked", form_reviewed: true,
                                                          resume_required: false, token: "ORGSELFBOOK1")
      org_session = create(:audition_session, audition_cycle: org_cycle, start_at: 2.days.from_now.change(hour: 18))
      booked = Audition.create!(auditionable: person, audition_session: org_session, accepted_at: Time.current)
      sign_in(user)
      post my_cancel_audition_path(booked)
      expect(owner.notifications.where(kind: "audition_session_canceled").count).to eq(1)
    end

    it "can't be done to someone else's session" do
      other = create(:user, password: password)
      create(:person, user: other, email: other.email_address).tap { |p| other.update!(default_person: p) }
      sign_in(other)
      post my_cancel_audition_path(audition)
      expect(Audition.exists?(audition.id)).to be(true)
    end
  end
end
