# frozen_string_literal: true

require "rails_helper"

# A reviewer chosen by name for an audition (Settings, Who reviews) opens that
# audition and votes in it, whatever else they can or can't open.
RSpec.describe "A chosen reviewer's way into an audition", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let(:reviewer) { create(:user, password: password) }
  let!(:reviewer_person) { create(:person, user: reviewer, name: "Robin Reviewer").tap { |person| reviewer.update!(default_person: person) } }
  let(:dana) { create(:person, name: "Dana Morris", user: create(:user)) }

  def audition_for(production)
    create(:audition_cycle, :video_upload, organization: org, production: production, active: true,
                                           reviewer_access_type: "specific", voting_enabled: true).tap do |cycle|
      create(:audition_request, audition_cycle: cycle, requestable: dana)
      AuditionReviewer.create!(audition_cycle: cycle, person: reviewer_person)
    end
  end

  def sign_in
    org.people << dana
    org.people << reviewer_person unless org.people.include?(reviewer_person)
    post handle_signin_path, params: { email_address: reviewer.email_address, password: password }
  end

  def opens_and_votes(cycle)
    get manage_audition_path(cycle)
    expect(response).to have_http_status(:ok), "the audition's page: #{response.status} #{response.location}"

    post manage_audition_person_vote_path(cycle, dana), params: { vote: AuditionRequestVote.votes.keys.first }
    expect(AuditionRequestVote.where(user: reviewer).count).to eq(1), "the vote: #{response.status} #{response.location} #{flash[:notice]}"
  end

  context "when the audition is the organization's own, with no production" do
    let!(:cycle) { audition_for(nil) }

    it "lets in a reviewer who has no place on the team" do
      sign_in
      opens_and_votes(cycle)
    end

    it "lets a reviewer whose role only views Sign-ups vote" do
      role = create(:organization_role, user: reviewer, organization: org, company_role: "viewer")
      role.apply_access!(roles: [], grants: { "signups" => "view" })
      sign_in
      opens_and_votes(cycle)
    end

    it "lets in a reviewer whose role gives Sign-ups nothing" do
      role = create(:organization_role, user: reviewer, organization: org, company_role: "viewer")
      role.apply_access!(roles: [ "bookkeeper" ])
      expect(OrganizationAccess.level(reviewer, org, :signups)).to eq("none")
      sign_in
      opens_and_votes(cycle)
    end

    it "opens nothing else in Sign-ups for them, and lets them change nothing" do
      role = create(:organization_role, user: reviewer, organization: org, company_role: "viewer")
      role.apply_access!(roles: [ "bookkeeper" ])
      other = create(:audition_cycle, :video_upload, organization: org, production: nil, active: true)
      sign_in
      closes_at = cycle.reload.closes_at

      get manage_audition_path(other)
      expect(response).to have_http_status(:redirect)
      get manage_audition_settings_path(cycle)
      expect(response).to have_http_status(:redirect)
      patch manage_close_audition_path(cycle)
      expect(response).to have_http_status(:redirect)
      delete manage_audition_path(cycle)
      expect(AuditionCycle.exists?(cycle.id)).to be(true)
      expect(cycle.reload.closes_at).to eq(closes_at)
    end
  end

  context "when the audition is a production's" do
    let(:production) { create(:production, organization: org, name: "Comic-Tease!") }
    let!(:cycle) { audition_for(production) }

    it "lets in a reviewer who has no place on the team" do
      sign_in
      opens_and_votes(cycle)
    end

    it "lists the audition in Sign-ups for them, and opens nothing else in the production" do
      sign_in

      get manage_signups_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(manage_audition_path(cycle))

      get manage_production_path(production)
      expect(response).to have_http_status(:redirect)
      get manage_casting_path
      expect(response.body).not_to include("Comic-Tease!")
      expect(reviewer.reload.accessible_productions).to be_empty
    end

    it "lets in someone from the talent pool when everyone in it reviews" do
      cycle.update!(reviewer_access_type: "all")
      cycle.audition_reviewers.destroy_all
      pool = TalentPool.find_by(production: production) || create(:talent_pool, production: production)
      pool.people << reviewer_person
      sign_in
      opens_and_votes(cycle)
    end
  end
end
