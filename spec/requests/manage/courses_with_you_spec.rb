# frozen_string_literal: true

require "rails_helper"

# A course another organization runs with someone under a contract (Tim,
# 2026-12-06, on Dan Feltey's Card Magic for Beginners): it isn't ticket
# sales, and it has a place in the contractor's own Courses, with each
# run's sessions, how many have registered, and who they are. Courses and
# Sign-ups sit in the side list's main part by use, like the Pro sections.
RSpec.describe "Courses under contract", type: :request do
  let(:password) { "Password123!" }
  let!(:owner) { create(:user) }
  let!(:venue) { create(:organization, :pro, owner: owner, name: "Stars and Garters") }
  let!(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user, name: "Dan Feltey").tap { |p| user.update!(default_person: p) } }
  let!(:contractor) { create(:contractor, organization: venue, person: person, name: "Dan Feltey") }
  let!(:course) { create(:production, organization: venue, production_type: "course", name: "Card Magic for Beginners") }
  let!(:contract) do
    create(:contract, :active, organization: venue, production: course, contractor: contractor,
                               contractor_name: contractor.name, contractor_email: contractor.email)
  end
  let!(:offering) { create(:course_offering, production: course, contract: contract, title: "Card Magic for Beginners", price_cents: 4_500, capacity: 12) }
  let!(:location) { create(:location, organization: venue) }
  let(:class_time) { 6.weeks.from_now.in_time_zone(venue.time_zone).change(hour: 13, min: 0) }
  let!(:rental) { create(:space_rental, contract: contract, location: location, starts_at: class_time, ends_at: class_time + 2.hours) }
  let!(:session) do
    course.shows.create!(date_and_time: class_time, duration_minutes: 120, location: location, space_rental: rental,
                         event_type: "class", course_offering: offering)
  end
  let!(:student) { create(:person, name: "Ada Lovelace") }
  let!(:registration) { create(:course_registration, course_offering: offering, person: student, amount_cents: 4_500) }

  def sign_in
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    get manage_welcome_path
  end

  def side_list_groups
    text = Nokogiri::HTML(response.body).text.squish
    main, more = text.split("Exit production mode", 2).first.split("More tools", 2)
    [ main.to_s, more.to_s ]
  end

  it "is in the contractor's Courses, with its run, and not in ticket sales" do
    sign_in
    theirs = Organization.find_by!(owner: user)
    expect(CoursesWithYou.any?(theirs)).to be(true)

    get manage_course_offerings_path
    expect(response).to redirect_to(manage_courses_with_you_path)
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Card Magic for Beginners, run with Stars and Garters", "1 of 12 registered", "$45 per person",
                                     manage_course_with_you_path(offering), manage_contract_with_you_path(contract))

    # Nobody sells tickets for a class: Ticketing has nothing from it.
    expect(TicketingDashboard.new(theirs).sold_elsewhere_productions).to be_empty
    get manage_sold_elsewhere_path
    expect(response).to redirect_to(manage_path)

    get manage_path
    main, more = side_list_groups
    expect(main).to include("Courses")
    expect(more).to include("Ticketing", "Sign-ups")
    expect(main).not_to include("Sign-ups")

    # One shape for every such line (the audit, 2026-12-06): the thing,
    # then "of your own". A course and a production are on every plan.
    get manage_courses_with_you_path
    expect(response.body).to include("Add a course of your own")
    get manage_shows_path
    expect(response.body).to include("data-own-production-way-in", "Add a production of your own", manage_productions_wizard_path)
    create(:production, organization: theirs, name: "Their Own Show")
    get manage_shows_path
    expect(response.body).not_to include("data-own-production-way-in")
  end

  it "shows a run's registration, sessions, and who has registered, by name only" do
    sign_in
    get manage_course_with_you_path(offering)
    expect(response).to have_http_status(:ok)
    html = response.body
    expect(html).to include("Registration open", "Ada Lovelace", "Registered (1)", course_shortlink_url(code: offering.short_code))
    expect(html).to include(class_time.strftime("%A, %B %-d, %Y"), "1:00 PM to 3:00 PM")
    expect(html).to include("Revenue share").or include("The contract says what this course pays.")
    expect(html).not_to include(student.email.to_s) if student.email.present?
  end

  it "keeps the registrations to itself when the contract doesn't share its sales" do
    contract.update!(shares_ticket_sales: false)
    sign_in
    get manage_courses_with_you_path
    expect(response.body).to include("Registrations aren&#39;t shared")
    get manage_course_with_you_path(offering)
    expect(response.body).to include("isn't sharing registrations for this contract")
    expect(response.body).not_to include("Ada Lovelace")
  end

  it "says on the production whose contract its dates follow, with a way to that contract" do
    sign_in
    theirs = Organization.find_by!(owner: user)
    production = ContractConnection.connected.find_by!(contract: contract, linked_organization: theirs).linked_production

    get manage_production_path(production)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Follows your contract with Stars and Garters", "data-production-follows", manage_contract_with_you_path(contract))
    expect(response.body).not_to include("First-party production", "data-sold-elsewhere")
    expect(response.body).to include(%(data-course-with-you="#{contract.id}"))

    get manage_productions_path
    expect(response.body).to include("Follows your contract with Stars and Garters")

    get manage_contracts_with_you_path
    expect(response.body).to include("data-row-production", "Its dates are in your production #{production.name}")
  end

  it "won't open a run of a course that isn't theirs" do
    other = create(:course_offering, production: create(:production, organization: venue, production_type: "course"), title: "Someone else's")
    sign_in
    get manage_course_with_you_path(other)
    expect(response).to redirect_to(manage_courses_with_you_path)
  end

  context "an organization with no courses or sign-ups of its own, and none from a contract" do
    let!(:plain_owner) { create(:user, password: password) }
    let!(:plain) { create(:organization, owner: plain_owner, name: "Free Couch") }
    let!(:plain_role) { create(:organization_role, :manager, user: plain_owner, organization: plain) }
    let!(:plain_production) { create(:production, organization: plain, name: "Couch Night") }

    before { post handle_signin_path, params: { email_address: plain_owner.email_address, password: password } }

    it "has Courses and Sign-ups under More tools until it uses them" do
      get manage_path
      main, more = side_list_groups
      expect(more).to include("Sign-ups", "Courses")
      expect(main).not_to include("Sign-ups")
      expect(main).not_to include("Courses")

      # Each still opens from there.
      get manage_course_offerings_path
      expect(response).to have_http_status(:ok)
      get manage_signups_path
      expect(response).to have_http_status(:ok)

      create(:course_offering, production: create(:production, organization: plain, production_type: "course", name: "Couch School"))
      create(:sign_up_form, production: plain_production)
      get manage_path
      main, more = side_list_groups
      expect(main).to include("Sign-ups", "Courses")
      expect(more).not_to include("Sign-ups")
    end
  end
end
