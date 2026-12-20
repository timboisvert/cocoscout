# frozen_string_literal: true

require "rails_helper"

# The organization's Sign-ups page (1.5.3, Tim 2026-12-19): every audition
# and sign-up in one list, the organization's own auditions among them, one
# New button, and closed ones behind a chip.
RSpec.describe "Manage sign-ups, organization level", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner, name: "Stars and Garters") }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:circus) { create(:production, organization: org, name: "Bright Star Circus") }
  let!(:rising) { create(:production, organization: org, name: "Rising Stars") }
  let!(:quiet) { create(:production, organization: org, name: "Laugh-Along, Live!") }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def page_doc(params = {})
    get manage_signups_path(params)
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end

  context "with an open audition, a paused form with dates ahead, and a closed audition" do
    let!(:cycle) { create(:audition_cycle, :video_upload, production: circus, active: true) }
    let!(:unreviewed) { create(:audition_request, audition_cycle: cycle) }
    let!(:reviewed) { create(:audition_request, audition_cycle: cycle) }
    let!(:vote) { AuditionRequestVote.create!(audition_request: reviewed, user: owner, vote: :yes) }

    let!(:paused_form) { create(:sign_up_form, :inactive, production: rising, scope: "repeated", name: "Rising Stars Rehearsals Sign-ups") }
    let!(:future_show) { create(:show, production: rising, date_and_time: 1.week.from_now) }
    let!(:instance) { create(:sign_up_form_instance, sign_up_form: paused_form, show: future_show) }

    let!(:closed_cycle) { create(:audition_cycle, :closed, production: rising, active: true) }

    it "gives each audition a row naming how people audition, its audition requests, and what is left to review" do
      row = page_doc.at_css("[data-signup-row='audition-#{cycle.id}']")
      expect(row.text).to include("Bright Star Circus auditions", "Audition · By video", "2 audition requests", "1 to review", "Open")
      expect(row.at_css("a[href='#{manage_audition_path(cycle)}']")).to be_present
    end

    it "says the paused form is paused, and keeps closed auditions and empty productions out" do
      text = page_doc.at_css("[data-signup-rows]").text
      expect(text).to include("Rising Stars Rehearsals Sign-ups", "Paused")
      expect(text).not_to include("Laugh-Along, Live!", "Waitlist")
      expect(page_doc.at_css("[data-signup-row='audition-#{closed_cycle.id}']")).to be_nil
    end

    it "shows closed ones under Closed, and filters by kind" do
      expect(page_doc(show: "closed").at_css("[data-signup-row='audition-#{closed_cycle.id}']")).to be_present
      forms_only = page_doc(show: "forms")
      expect(forms_only.text).to include("Rising Stars Rehearsals Sign-ups")
      expect(forms_only.at_css("[data-signup-row='audition-#{cycle.id}']")).to be_nil
      auditions_only = page_doc(show: "auditions")
      expect(auditions_only.text).not_to include("Rising Stars Rehearsals Sign-ups")
    end

    it "gives home the same number" do
      get manage_path
      expect(response.body).to include("1 audition request to review")
    end
  end

  it "lists the organization's own audition, and keeps a closed one with decisions to notify among the current" do
    own = create(:audition_cycle, :organizations, organization: org, name: "Company auditions", auditions_by: "in_person")
    person = create(:person)
    create(:audition_request, audition_cycle: own, requestable: person)
    own.update!(active: false)
    AuditionDecision.create!(audition_cycle: own, person: person, outcome: "not_this_time")

    row = page_doc.at_css("[data-signup-row='audition-#{own.id}']")
    expect(row.text).to include("Company auditions", "For the organization", "1 to notify", "Closed")
    expect(row.text).to include("Notify 1")
  end

  it "has one New button with Audition and Sign-up, and the New audition window" do
    doc = page_doc
    menu = doc.at_css("[data-controller~='action-menu']")
    expect(menu.text).to include("Audition", "Sign-up")
    window = doc.at_css("#new-audition")
    expect(window.text).to include("A production", "The organization", "Their request is enough", "By video", "In person", "Their choice", "They choose a session")
    expect(window["class"]).to include("hidden")
    expect(page_doc(new: "audition").at_css("#new-audition")["class"]).not_to include("hidden")
  end

  it "sends a production's old Sign-ups address to the one list" do
    get manage_signups_production_path(circus)
    expect(response).to redirect_to(manage_signups_path)
  end

  context "with an archived sign-up" do
    let!(:form) { create(:sign_up_form, production: rising, scope: "repeated", name: "Rising Stars Sign-ups") }

    before { form.archive! }

    it "lists it under Archived, and restores it turned off" do
      expect(page_doc.at_css("[data-signup-filters]").text).to include("Archived")

      row = page_doc(show: "archived").at_css("[data-signup-row='archived-#{form.id}']")
      expect(row.text.squish).to include("Rising Stars Sign-ups", "Rising Stars · Archived #{form.archived_at.strftime('%B %-d, %Y')}")
      expect(row.at_css("form")["action"]).to eq(manage_unarchive_signups_form_path(rising, form))

      patch manage_unarchive_signups_form_path(rising, form)
      expect(flash[:notice]).to eq("Rising Stars Sign-ups is restored, and turned off until you turn it on.")
      expect(form.reload).to have_attributes(archived_at: nil, active: false)
      expect(page_doc.at_css("[data-signup-filters]").text).not_to include("Archived")
    end

    it "sends the old lists of sign-ups to this page" do
      get manage_signups_all_forms_path
      expect(response).to redirect_to(manage_signups_path)
      get manage_signups_forms_path(rising)
      expect(response).to redirect_to(manage_signups_path)
      get manage_signups_forms_archived_path(rising)
      expect(response).to redirect_to(manage_signups_path(show: "archived"))
    end
  end
end
