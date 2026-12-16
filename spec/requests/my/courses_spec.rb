# frozen_string_literal: true

require "rails_helper"

# Tim, 2026-12-16: "Why does it show me that there? I'm not registered for
# it." A checkout he opened and never paid for said "Registered".
RSpec.describe "My Courses", type: :request do
  let(:password) { "Password123!" }
  let(:user) { create(:user, password: password) }
  let(:person) { create(:person, user: user, email: user.email_address) }
  let(:production) { create(:production, organization: create(:organization, :pro)) }
  let(:offering) { create(:course_offering, production: production, title: "Card Magic for Beginners") }

  before do
    create(:show, production: production, course_offering_id: offering.id, date_and_time: 10.days.from_now)
    user.update!(default_person: person) if user.respond_to?(:default_person=)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  def register(status, **attrs) = create(:course_registration, course_offering: offering, person: person, user: user, status: status, **attrs)

  it "leaves out a checkout that was never paid, and a request declined" do
    %w[expired pending declined].each { |status| register(status, paid_at: nil) }

    get my_courses_path
    expect(response.body).not_to include("Card Magic for Beginners")
    get my_course_path(offering)
    expect(response).to have_http_status(:not_found)
  end

  it "shows a course once, by the registration that counts" do
    register("confirmed", registered_at: 3.days.ago)
    register("refunded", registered_at: 1.day.ago)
    register("expired", paid_at: nil)

    get my_courses_path
    expect(response.body.scan("Card Magic for Beginners").size).to eq(1)
    expect(response.body).to include("Registered", "1 session")
    expect(response.body).not_to include("Refunded", "1 sessions")
  end

  it "says a seat that waits for approval is requested, not registered" do
    register("requested", paid_at: nil)

    get my_courses_path
    expect(response.body).to include("Card Magic for Beginners", "Requested")
    expect(response.body).not_to include("Registered")
  end
end
