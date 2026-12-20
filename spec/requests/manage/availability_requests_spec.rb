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
    expect(window.text.squish).to include("Request availability", "Who it goes to", "1 of 2 people with a CocoScout account", "Answer by", "Send the request")
    expect(window.css("input[name='show_ids[]'][checked]").size).to eq(2)
    # Ticked to begin with: whoever has not answered every date
    expect(window.css("input[name='person_ids[]']").to_h { |box| [ box["value"].to_i, box["checked"].present? ] }).to eq(ada.id => false, bo.id => true)

    get manage_casting_availability_path(production, request: 1)
    expect(page.at_css("#request-availability")["class"]).not_to include("hidden")
  end

  it "sends to whoever has not answered, says where it stands, and reminds them" do
    expect {
      perform_enqueued_jobs do
        post manage_casting_availability_request_path(production), params: { show_ids: [ first.id, second.id ], person_ids: [ bo.id ], reply_by: 5.days.from_now.to_date.iso8601, note: "Tech week is the 3rd." }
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

  it "goes to the people ticked who this production casts from, and needs a date and a person" do
    stranger = create(:person, name: "Cy Wren", user: create(:user)).tap { |p| org.people << p }
    post manage_casting_availability_request_path(production), params: { show_ids: [ first.id ], person_ids: [ ada.id, bo.id, stranger.id ], reply_by: 5.days.from_now.to_date.iso8601 }
    expect(AvailabilityRequest.last.person_ids).to contain_exactly(ada.id, bo.id)

    expect {
      post manage_casting_availability_request_path(production), params: { show_ids: [], person_ids: [ bo.id ], reply_by: 5.days.from_now.to_date.iso8601 }
    }.not_to change(AvailabilityRequest, :count)
    expect {
      post manage_casting_availability_request_path(production), params: { show_ids: [ first.id ], reply_by: 5.days.from_now.to_date.iso8601 }
    }.not_to change(AvailabilityRequest, :count)
  end

  # Tim, 2026-12-19, on Ronnie's worry that a performer in a pool five
  # productions use would have every date of all five to answer: a
  # production asks without a request only its own pool and pools kept for
  # it among chosen productions. Anyone else is asked when a request names
  # them, for the dates it names.
  it "asks on My Tasks only from a production's own pool and chosen pools, and others when a request names them" do
    open_pool = create(:talent_pool, :for_any, organization: org, name: "Burlesque performers")
    kept = create(:talent_pool, :for_any, organization: org, name: "Saturday company", any_production: false)
    kept.keep_for!([ production ])
    production.talent_pool_shares.create!(talent_pool: open_pool)
    cy = create(:person, name: "Cy Wren", user: create(:user)).tap { |p| org.people << p }
    di = create(:person, name: "Di Moss", user: create(:user)).tap { |p| org.people << p }
    create(:talent_pool_membership, talent_pool: open_pool, member: cy)
    create(:talent_pool_membership, talent_pool: kept, member: di)

    asked = ->(person) { CastFrom.asked_shows([ person.id ]).map(&:id) }
    expect(asked.call(bo)).to contain_exactly(first.id, second.id)
    expect(asked.call(di)).to contain_exactly(first.id, second.id)
    expect(asked.call(cy)).to be_empty
    expect(production.cast_from_ids).to include(cy.id) # still someone to cast

    get manage_casting_availability_path(production)
    window = page.at_css("#request-availability")
    ticks = window.css("input[name='person_ids[]']").to_h { |box| [ box["value"].to_i, box["checked"].present? ] }
    expect(ticks).to eq(ada.id => false, bo.id => true, cy.id => false, di.id => true)
    expect(window.css("button").map { |button| button.text.squish }).to include("Burlesque performers (1)", "Saturday company (1)")

    post manage_casting_availability_request_path(production), params: { show_ids: [ second.id ], person_ids: [ cy.id ], reply_by: 5.days.from_now.to_date.iso8601 }
    expect(asked.call(cy)).to eq([ second.id ])
    expect(TaskListService.new(cy.user).open_availability_items.map { |item| item[:show].id }).to eq([ second.id ])
    expect(TaskListService.new(bo.user).open_availability_items.map { |item| item[:show].id }).to contain_exactly(first.id, second.id)
  end

  it "shows the performer who requested it and by when, on My Tasks" do
    post manage_casting_availability_request_path(production), params: { show_ids: [ first.id, second.id ], person_ids: [ bo.id ], reply_by: 5.days.from_now.to_date.iso8601 }
    delete signout_path rescue nil
    post handle_signin_path, params: { email_address: bo.user.email_address, password: bo.user.password }
    get my_tasks_path

    expect(page.at_css("[data-availability-requested]")&.text.to_s.squish).to include("#{org.name} requested your availability for #{production.name} by")
  end
end
