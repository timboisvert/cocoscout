# frozen_string_literal: true

require "rails_helper"

# Request availability (Tim, 2026-12-18): one window on Availability, not a
# questionnaire. Performers answer on My Tasks, and the page shows who has
# still to answer, with a reminder.
RSpec.describe "Requesting availability", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:production) { create(:production, organization: org, casting_setup_completed: true) }
  let!(:first) { create(:show, production: production, date_and_time: 2.weeks.from_now) }
  let!(:second) { create(:show, production: production, date_and_time: 3.weeks.from_now) }
  let(:ada) { create(:person, name: "Ada Lark", user: create(:user)).tap { |p| org.people << p } }
  let(:bo)  { create(:person, name: "Bo Finch", user: create(:user)).tap { |p| org.people << p } }

  before do
    [ ada, bo ].each { |person| create(:talent_pool_membership, talent_pool: production.talent_pool, member: person) }
    # Ada has answered both dates already
    [ first, second ].each { |show| ShowAvailability.create!(show: show, available_entity: ada, status: :available) }
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  def page = Nokogiri::HTML(response.body)

  it "opens one window from Availability, with nothing about questionnaires" do
    get manage_casting_availability_path(production)

    expect(response.body).not_to include("Questionnaires", "questionnaires/new")
    window = page.at_css("#request-availability")
    expect(window["class"]).to include("hidden")
    expect(window.text.squish).to include("Request availability", "People who have not answered every date", "1 person: Bo Finch.", "Everyone this production casts from", "Answer by", "Send the request")
    expect(window.css("input[name='show_ids[]'][checked]").size).to eq(2)

    get manage_casting_availability_path(production, request: 1)
    expect(page.at_css("#request-availability")["class"]).not_to include("hidden")
  end

  it "sends to whoever has not answered, says where it stands, and reminds them" do
    expect {
      perform_enqueued_jobs do
        post manage_casting_availability_request_path(production), params: { show_ids: [ first.id, second.id ], people: "missing", reply_by: 5.days.from_now.to_date.iso8601, note: "Tech week is the 3rd." }
      end
    }.to change { Notification.where(user: bo.user).count }.by(1).and change { Notification.where(user: ada.user).count }.by(0)
    made = AvailabilityRequest.last
    expect(made.person_ids).to eq([ bo.id ])
    expect(made.note).to eq("Tech week is the 3rd.")
    expect(response).to redirect_to(manage_casting_availability_path(production))

    get manage_casting_availability_path(production)
    line = page.at_css("[data-availability-request]").text.squish
    expect(line).to include("1 person has not answered every date", "0 of 1 have answered")

    expect {
      perform_enqueued_jobs { post manage_casting_availability_remind_path(production, made) }
    }.to change { Notification.where(user: bo.user).count }.by(1)
    expect(made.reload.reminded_at).to be_present

    # Once Bo answers, there is nothing to do and the line goes away
    [ first, second ].each { |show| ShowAvailability.create!(show: show, available_entity: bo, status: :unavailable) }
    get manage_casting_availability_path(production)
    expect(page.at_css("[data-availability-request]")).to be_nil
  end

  it "goes to everyone when chosen, and needs a date" do
    post manage_casting_availability_request_path(production), params: { show_ids: [ first.id ], people: "everyone", reply_by: 5.days.from_now.to_date.iso8601 }
    expect(AvailabilityRequest.last.person_ids).to contain_exactly(ada.id, bo.id)

    expect {
      post manage_casting_availability_request_path(production), params: { show_ids: [], people: "everyone", reply_by: 5.days.from_now.to_date.iso8601 }
    }.not_to change(AvailabilityRequest, :count)
  end

  it "shows the performer who requested it and by when, on My Tasks" do
    post manage_casting_availability_request_path(production), params: { show_ids: [ first.id, second.id ], people: "missing", reply_by: 5.days.from_now.to_date.iso8601 }
    delete signout_path rescue nil
    post handle_signin_path, params: { email_address: bo.user.email_address, password: bo.user.password }
    get my_tasks_path

    expect(page.at_css("[data-availability-requested]")&.text.to_s.squish).to include("#{org.name} requested your availability for #{production.name} by")
  end
end
