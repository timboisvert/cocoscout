# frozen_string_literal: true

require "rails_helper"

# One window starts a course or another run of one (NewCourseRun), in place
# of the six-step set-up: it makes a draft, and the draft's page says what
# was set, each line with Change, and opens registration.
RSpec.describe "Starting a course in one window", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, name: "Stars & Garters", owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:teacher) { create(:person, name: "Dee Lovely").tap { |one| one.organizations << org } }
  let!(:location) { create(:location, organization: org, name: "The Loft") }

  before do
    travel_to Time.zone.local(2027, 1, 4, 12, 0)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  def doc = Nokogiri::HTML(response.body)

  def start(**fields)
    fields = { location_id: location.id }.merge(fields)
    post manage_create_course_run_path, params: { course_run: { course: "new", title: "Clown Lab", source: "own", starts_on: "2027-02-02", starts_at: "19:00",
                                                                minutes: "90", sessions: "1", price: "45", seats: "12" }.merge(fields) }
  end

  it "opens with its fields, and the old set-up's address lands on it" do
    get manage_new_course_run_path
    window = doc.at_css("#new-course")
    expect(window.text.squish).to include("New course", "Who teaches", "When it meets", "Price and seats", "It starts as a draft")
    expect(window.text).not_to include("On a contract", "Pay what you can")

    get "/manage/courses/wizard/start"
    expect(response).to redirect_to("/manage/courses/new")
  end

  it "makes a draft with its weekly sessions, instructor, pay, price, and seats, and lands on the draft's page" do
    start(sessions: "4", location_id: location.id, instructor_id: teacher.id, instructor_on_team: "1", pay: "percentage", pay_share: "60")
    run = CourseOffering.sole
    expect(response).to redirect_to(manage_course_offering_path(run))
    expect(flash[:notice]).to eq("Clown Lab is a draft. Nobody can register until you open registration.")
    expect(run).to have_attributes(status: "draft", title: "Clown Lab", price_cents: 4_500, pricing: "fixed", capacity: 12, own_prices: false, own_instructors: false)
    expect(run.production).to have_attributes(name: "Clown Lab", production_type: "course")
    zone = ActiveSupport::TimeZone[org.time_zone]
    expect(run.sessions.order(:date_and_time).map { |one| one.date_and_time.in_time_zone(zone).strftime("%F %H:%M") })
      .to eq([ "2027-02-02 19:00", "2027-02-09 19:00", "2027-02-16 19:00", "2027-02-23 19:00" ])
    expect(run.sessions.pluck(:duration_minutes, :location_id).uniq).to eq([ [ 90, location.id ] ])
    expect(run.closes_at).to eq(run.sessions.minimum(:date_and_time))
    expect(run.course_offering_instructors.sole).to have_attributes(person_id: teacher.id, payout_type: "percentage", payout_percentage: 60)
    expect(CourseInstructor.where(production_id: run.production_id).sole).to have_attributes(person_id: teacher.id, payout_type: "percentage")
    expect(ProductionPermission.where(production: run.production).pluck(:user_id)).to include(owner.id)

    get manage_course_offering_path(run)
    box = doc.at_css("[data-run-draft]")
    expect(box.text.squish).to include("This run is a draft", "Clown Lab", "Dee Lovely (60% of what a run takes in, after fees)", "4 sessions", "The Loft",
                                       "$45.00 per student · 12 seats", "Students register and pay straight away", "No description yet", "Open registration")
    expect(box.css("[data-draft-line] a").map { |a| a["href"] }).to include(manage_edit_course_offering_path(run, tab: 1), manage_edit_course_offering_path(run, tab: 2))
    expect(doc.css("form[action='#{manage_open_course_offering_path(run)}']").size).to eq(1)
    expect(doc.at_css("[data-run-students]")).to be_nil

    post manage_open_course_offering_path(run)
    expect(run.reload).to be_open
    get manage_course_offering_path(run)
    expect(doc.at_css("[data-run-draft]")).to be_nil
    expect(doc.at_css("[data-run-students]")).to be_present
  end

  it "says what is missing, keeps what was entered, and makes nothing" do
    expect { start(title: " ", starts_on: "", price: "", pay: "flat", pay_amount: "", location_id: "") }.not_to change(Production, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(doc.at_css("#new-course [role=alert]").text).to include("Enter the course's name.", "Choose the day of the first session.", "Choose where it meets.",
                                                                  "Enter the amount the instructor is paid for a run.", "Enter a price. Enter 0 for a course that costs nothing.")
    expect(doc.at_css("#course_run_seats")["value"]).to eq("12")
    expect(CourseOffering.count).to eq(0)
  end

  it "prices a course at $0, online, with no limit on seats" do
    start(price: "0", seats: "", location_id: "online")
    run = CourseOffering.sole
    expect(run).to have_attributes(price_cents: 0, capacity: nil)
    expect(run.sessions.sole.is_online).to be(true)
  end

  it "refuses Pay what you can until Courses settings allow it, then starts the course that way" do
    start(pricing: "pay_what_you_can")
    expect(doc.at_css("#new-course [role=alert]").text).to include("Your Courses settings don't allow Pay what you can")

    org.update!(course_pwyc_enabled: true)
    start(pricing: "pay_what_you_can", price: "")
    run = CourseOffering.sole
    expect(run).to have_attributes(pricing: "pay_what_you_can", price_cents: 0, own_prices: false)
    expect(run.production.course_setup.pricing).to eq("pay_what_you_can")
    get manage_course_offering_path(run)
    expect(doc.at_css("[data-draft-line='Price and seats']").text.squish).to include("Pay what you can · 12 seats")
  end

  describe "another run of a course" do
    let!(:first) do
      start(instructor_id: teacher.id, pay: "flat", pay_amount: "200")
      CourseOffering.sole.tap { |run| run.update!(subtitle: "For beginners", description: "Red noses.") }
    end

    it "is offered by name, uses the course's instructor, pay, price, and seats, and asks only when it meets" do
      get manage_new_course_run_path(course_id: first.production_id)
      expect(doc.at_css("#course_run_course option[selected]").text).to eq("Another run of Clown Lab")
      expect(doc.at_css("#new-course").text.squish).to include("The run uses its course's instructors, what they are paid, the price, and the seats.")

      expect { start(course: first.production_id, title: "", starts_on: "2027-03-02", price: "", seats: "") }.not_to change(Production, :count)
      run = first.production.course_offerings.where.not(id: first.id).sole
      expect(run).to have_attributes(status: "draft", title: "Clown Lab", subtitle: "For beginners", price_cents: 4_500, capacity: 12, own_prices: false, own_instructors: false)
      expect(run.description.to_s).to include("Red noses.")
      expect(run.course_offering_instructors.sole).to have_attributes(person_id: teacher.id, payout_type: "flat", payout_cents: 20_000)
      expect(first.reload.own_instructors).to be(false)
    end
  end

  describe "on a contract (Pro)" do
    let!(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
    let!(:contract) { create(:contract, :active, organization: org, contractor_name: "Thea Example") }
    let!(:booking) { create(:production, organization: org, name: "Rental Show", production_type: :third_party).tap { |one| contract.update!(production: one) } }
    let!(:date) { create(:show, production: booking, location: location, date_and_time: Time.zone.local(2027, 2, 6, 13, 0)) }

    it "offers the contract and its dates, takes over the contract's production, and makes those dates the sessions" do
      get manage_new_course_run_path
      expect(doc.at_css("#new-course").text.squish).to include("On a contract", "Thea Example", "Saturday, February 6, 2027 at 1:00 PM")

      expect { start(source: "contract", contract_id: contract.id, show_ids: [ date.id ], starts_on: "", instructor_id: teacher.id, pay: "percentage", pay_share: "60") }
        .not_to change(Production, :count)
      run = CourseOffering.sole
      expect(run).to have_attributes(status: "draft", contract_id: contract.id, production_id: booking.id, price_cents: 4_500)
      expect(booking.reload).to have_attributes(name: "Clown Lab", production_type: "course")
      expect(date.reload).to have_attributes(course_offering_id: run.id, event_type: "class")
      expect(run.course_offering_instructors.sole).to have_attributes(person_id: teacher.id, payout_type: "none")

      get manage_course_offering_path(run)
      expect(doc.at_css("[data-draft-line='Instructor']").text.squish).to include("Dee Lovely. The contract with Thea Example decides what is paid")
    end

    it "needs a contract and one of its dates" do
      start(source: "contract", contract_id: "", starts_on: "")
      expect(doc.at_css("#new-course [role=alert]").text).to include("Choose the contract this run is on.")
      start(source: "contract", contract_id: contract.id, starts_on: "")
      expect(doc.at_css("#new-course [role=alert]").text).to include("Choose at least one of the contract's dates.")
      expect(CourseOffering.count).to eq(0)
    end

    it "prices the run Pay what you can with the contract's minimum when the contract does, whatever Courses settings say" do
      contract.update!(draft_data: (contract.draft_data || {}).merge("ticketing" => { "pricing" => "pay_what_you_can", "minimum" => "5.00" }))
      expect(org.course_pwyc_enabled?).to be(false)
      get manage_new_course_run_path
      expect(doc.at_css("[data-contract-dates='#{contract.id}']").text.squish).to include("The contract prices the course Pay what you can")

      start(source: "contract", contract_id: contract.id, show_ids: [ date.id ], starts_on: "", price: "")
      expect(CourseOffering.sole).to have_attributes(pricing: "pay_what_you_can", price_cents: 500)
    end
  end

  it "does not offer a contract on the Producer plan, and ignores one that is posted" do
    contract = create(:contract, :active, organization: org, contractor_name: "Thea Example")
    get manage_new_course_run_path
    expect(doc.at_css("#new-course").text).not_to include("On a contract")
    start(source: "contract", contract_id: contract.id)
    expect(doc.at_css("#new-course [role=alert]").text).to include("Choose the contract this run is on.")
  end

  it "does not open registration for a run with no sessions" do
    start
    run = CourseOffering.sole
    run.sessions.destroy_all
    get manage_course_offering_path(run)
    expect(doc.at_css("[data-run-draft]").text.squish).to include("Add its sessions first.", "Add sessions")
    post manage_open_course_offering_path(run)
    expect(flash[:alert]).to eq("Add the run's sessions before opening registration.")
    expect(run.reload).to be_draft
  end
end
