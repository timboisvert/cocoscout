# frozen_string_literal: true

require "rails_helper"

# The show wizard's Review and create has a Tickets row when the organization
# runs its own ticketing and the production sells on CocoScout (Tim,
# 2026-12-12). It says whether the new date goes on sale by the production's
# event types (the box office's, Shows to start), and its Edit opens a window
# to choose for this date alone, which the date keeps as its own answer.
RSpec.describe "Show wizard and the Tickets row", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, name: "Boylesque") }
  let!(:location) { create(:location, organization: org) }
  let(:wizard_cache) { ActiveSupport::Cache::MemoryStore.new }
  let(:setup) { production.production_ticketing.reload }

  before do
    allow(Rails).to receive(:cache).and_return(wizard_cache)
    TicketsAnswer.apply!(production, mode: "cocoscout", tiers: [ { "name" => "General", "price" => "20", "seats" => "60" } ])
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  def page = CGI.unescapeHTML(response.body)

  def walk_to_review(event_type: "show", recurring: true)
    post manage_shows_wizard_save_event_type_path(production), params: { event_type: event_type }
    schedule = if recurring
      { event_frequency: "recurring", recurrence_start_datetime: 2.weeks.from_now.change(hour: 20).strftime("%Y-%m-%dT%H:%M"),
        recurrence_pattern: "weekly", recurrence_end_date: 5.weeks.from_now.to_date.iso8601 }
    else
      { event_frequency: "single", date_and_time: 10.days.from_now.change(hour: 19).strftime("%Y-%m-%dT%H:%M") }
    end
    post manage_shows_wizard_save_schedule_path(production), params: schedule.merge(duration_minutes: "120")
    post manage_shows_wizard_save_location_path(production), params: { is_online: "false", location_id: location.id }
    post manage_shows_wizard_save_details_path(production), params: { secondary_name: "" }
    get manage_shows_wizard_review_path(production)
  end

  it "says a show's dates go on sale, and keeps them off CocoScout when Edit says not to" do
    walk_to_review
    expect(page).to include("Each show goes on sale on CocoScout right away, at General $20.00.",
                                     "Boylesque sells tickets for its shows.", "Tickets for these dates",
                                     "Change your box office's event types", "Usual for its shows")
    expect(page).not_to include("Not this one", "Changed for these dates")

    post manage_shows_wizard_save_tickets_path(production), params: { tickets_choice: "skip" }
    follow_redirect!
    expect(page).to include("Tickets won't be sold for these dates.",
                                     "You chose not to sell tickets for these dates. The other shows of Boylesque still go on sale.",
                                     "Changed for these dates")

    post manage_shows_wizard_create_path(production)
    shows = production.shows.to_a
    expect(shows.size).to be >= 3
    expect(shows.map(&:tickets_mode).uniq).to eq([ "none" ])
    expect(setup.matching_shows).to be_empty
    ProductionTicketingDates.sync!(setup)
    expect(TicketListing.where(show_id: shows.map(&:id))).to be_empty
  end

  it "lists a show's dates when nothing says otherwise" do
    walk_to_review
    post manage_shows_wizard_create_path(production)
    expect(production.shows.pluck(:tickets_mode).uniq).to eq([ nil ])
    ProductionTicketingDates.sync!(setup)
    expect(TicketListing.where(show_id: production.shows.select(:id)).count).to eq(production.shows.count)
  end

  # Tim: "it says ticketing won't be created for this because it's a rehearsal".
  it "says a rehearsal isn't sold, and sells it when Edit says to" do
    walk_to_review(event_type: "rehearsal", recurring: false)
    expect(page).to include("Tickets won't be sold for this date, because it's a rehearsal.",
                                     "Boylesque sells tickets for its shows only.", "Choose Edit to sell tickets for it anyway.",
                                     "Usual for its rehearsals")

    post manage_shows_wizard_save_tickets_path(production), params: { tickets_choice: "sell" }
    follow_redirect!
    expect(page).to include("This rehearsal goes on sale on CocoScout right away, at General $20.00.",
                                     "You chose to sell tickets for this date. The other rehearsals of Boylesque still aren't sold.")

    perform_enqueued_jobs { post manage_shows_wizard_create_path(production) }
    show = production.shows.sole
    expect(show.tickets_mode).to eq("cocoscout")
    expect(show.ticket_listing).to have_attributes(status: "on_sale")
  end

  it "sells a rehearsal when the box office's event types include rehearsals" do
    TicketingProfile.for(org).update!(ticketed_event_types: %w[show rehearsal])
    walk_to_review(event_type: "rehearsal", recurring: false)
    expect(page).to include("This rehearsal goes on sale on CocoScout right away",
                                     "Boylesque sells tickets for its shows and rehearsals.")
  end

  it "picks the date for a production that sells only the dates it chooses" do
    setup.update!(event_matching: "manual")
    walk_to_review(recurring: false)
    expect(page).to include("Tickets won't be sold for this date.", "Boylesque sells tickets only for the dates you choose.",
                                     "Choose the dates for Boylesque", "Usual for its dates")

    post manage_shows_wizard_save_tickets_path(production), params: { tickets_choice: "sell" }
    perform_enqueued_jobs { post manage_shows_wizard_create_path(production) }
    show = production.shows.sole
    expect(show.tickets_mode).to be_nil
    expect(setup.selected_shows).to eq([ show ])
    expect(show.reload.ticket_listing).to be_present
  end

  it "has no Tickets row when the production sells its tickets somewhere else" do
    production.update!(tickets_mode: "elsewhere", tickets_url: "https://www.eventbrite.com/e/1")
    walk_to_review
    expect(page).not_to include("data-review-tickets", "wizard-tickets-window")
  end

  it "has no Tickets row while the production's ticketing is turned off" do
    setup.update!(enabled: false)
    walk_to_review
    expect(page).not_to include("data-review-tickets")
  end

  # A producer without Ticketing reads the row but can't change it.
  it "shows a producer the row without Edit, and keeps the production's rule" do
    producer = create(:user, password: password)
    create(:organization_role, user: producer, organization: org, company_role: "member")
    ProductionPermission.create!(user: producer, production: production, role: "manager")
    get signout_path
    post handle_signin_path, params: { email_address: producer.email_address, password: password }
    post set_organization_path(id: org.id)

    walk_to_review(event_type: "rehearsal", recurring: false)
    expect(page).to include("Tickets won't be sold for this date, because it's a rehearsal.")
    expect(page).not_to include("wizard-tickets-window", "Choose Edit")

    post manage_shows_wizard_save_tickets_path(production), params: { tickets_choice: "sell" }
    post manage_shows_wizard_create_path(production)
    expect(production.shows.sole.tickets_mode).to be_nil
  end
end
