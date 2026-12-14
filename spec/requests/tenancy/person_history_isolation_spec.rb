# frozen_string_literal: true

require "rails_helper"

# A contact's History (the tile and the window on the contact's page, and the
# tile on the two audition pages) is one organization's view of a person who
# may belong to several. It was built from the person alone, so a manager at
# one organization read what the person did at another, with the other
# organization's name on shift entries (found 2026-12-13). Each page here
# shows this organization's entries and none of the other's.
RSpec.describe "A contact's History stays inside the organization reading it", type: :request do
  let(:password) { "Password123!" }

  let(:manager) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: manager, name: "Home Playhouse") }
  let!(:manager_role) { create(:organization_role, :manager, user: manager, organization: org) }
  let!(:production) { create(:production, organization: org, name: "Home Revue") }

  let!(:other_org) { create(:organization, :pro, owner: create(:user), name: "Away Theater Company") }
  let!(:other_production) { create(:production, organization: other_org, name: "Away Revue") }

  # In both organizations.
  let!(:person) do
    create(:person, name: "Dana Morris", user: create(:user)).tap do |dana|
      org.people << dana
      other_org.people << dana
    end
  end

  # Here: an audition sign-up and an audition, a while ago.
  let!(:cycle) { create(:audition_cycle, production: production, active: true) }
  let!(:audition_session) do
    create(:audition_session, audition_cycle: cycle, location: create(:location, organization: org, name: "Home Stage"),
                              start_at: 3.days.ago, end_at: 3.days.ago + 1.hour)
  end
  let!(:audition_request) { create(:audition_request, audition_cycle: cycle, requestable: person, created_at: 5.days.ago) }
  let!(:audition) { create(:audition, auditionable: person, audition_request: audition_request, audition_session: audition_session) }

  # There, all newer than anything here: a shift dropped, a course, and a
  # role in a show whose casting is final.
  before do
    shift = create(:shift, organization: other_org, house_role: create(:house_role, organization: other_org, name: "Away Bar"))
    create(:shift_vacancy, shift: shift, vacated_by: person, vacated_at: 1.hour.ago, reason: "Away reason")
    create(:course_registration, person: person, registered_at: 2.hours.ago,
           course_offering: create(:course_offering, production: other_production, title: "Away Improv 101"))
    other_show = create(:show, production: other_production, casting_finalized_at: 3.hours.ago)
    create(:show_person_role_assignment, show: other_show, assignable: person,
           role: create(:role, production: other_production, name: "Away Lead"))

    post handle_signin_path, params: { email_address: manager.email_address, password: password }
  end

  def history_tile
    Nokogiri::HTML(response.body).at_css("[data-controller='history-modal']").text.squish
  end

  it "shows this organization's latest entry on the contact's page, though another organization's is newer" do
    get manage_person_path(person)

    expect(response).to have_http_status(:ok)
    expect(history_tile).to include("Auditioned", "Home Revue")
    expect(response.body).not_to include("Away")
  end

  it "lists only this organization's entries in the History window" do
    get history_manage_person_path(person), as: :json

    expect(response).to have_http_status(:ok)
    json = response.parsed_body
    expect(json["html"]).to include("Auditioned", "Signed up to audition", "Home Revue")
    expect(json["html"]).not_to include("Away")
    expect(json["has_more"]).to be(false)
  end

  it "pages the History window through this organization's entries only" do
    get history_manage_person_path(person), params: { limit: 1 }, as: :json
    first = response.parsed_body
    expect(first["html"]).to include("Auditioned")
    expect(first["has_more"]).to be(true)

    get history_manage_person_path(person), params: { limit: 1, before: first["next_before"] }, as: :json
    second = response.parsed_body
    expect(second["html"]).to include("Signed up to audition")
    expect(second["html"]).not_to include("Away")
    expect(second["has_more"]).to be(false)
  end

  it "shows this organization's latest entry on the audition sign-up's page" do
    get manage_signups_auditions_cycle_request_path(production, cycle, audition_request)

    expect(response).to have_http_status(:ok)
    expect(history_tile).to include("Auditioned", "Home Revue")
    expect(response.body).not_to include("Away")
  end

  it "shows this organization's latest entry on the audition's page" do
    get manage_signups_auditions_cycle_session_audition_path(production, cycle, audition_session, audition)

    expect(response).to have_http_status(:ok)
    expect(history_tile).to include("Auditioned", "Home Revue")
    expect(response.body).not_to include("Away")
  end

  it "says there is no activity yet for a contact whose only activity is at another organization" do
    newcomer = create(:person, name: "Priya Kaur", user: create(:user)).tap { |priya| org.people << priya }
    create(:course_registration, person: newcomer, registered_at: 1.hour.ago,
           course_offering: create(:course_offering, production: other_production, title: "Away Clown"))

    get manage_person_path(newcomer)
    expect(history_tile).to include("No activity yet")
    expect(response.body).not_to include("Away")

    get history_manage_person_path(newcomer), as: :json
    expect(response.parsed_body["html"]).to be_blank
    expect(response.parsed_body["has_more"]).to be(false)
  end
end
