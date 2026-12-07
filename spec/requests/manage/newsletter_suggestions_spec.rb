# frozen_string_literal: true

require "rails_helper"

# "Worth an email" (newsletters plan, step 8). The redesign took the box off
# the Newsletters home (Tim, 2026-12-07): the suggestions belong on the first
# screen of New email, where someone has already decided to write. The rules
# (NewsletterSuggestions), starting an email from one, and "Not now" stay.
RSpec.describe "Worth an email", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:owner_person) { create(:person, user: owner, name: "Tim Owner").tap { |p| owner.update!(default_person: p) } }
  let!(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:main) { MailingList.main_for!(org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:production) { create(:production, organization: org, name: "Laugh-Along Live") }
  let(:show) { create(:show, production: production, date_and_time: 6.days.from_now.change(hour: 20)) }

  def doc = Nokogiri::HTML(response.body)

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    post set_organization_path(id: org.id)
    main.mailing_list_memberships.create!(follower: Follower.for!(org, "jordan@example.com"))
  end

  it "draws nothing when there is nothing to suggest" do
    get manage_mailing_lists_path
    expect(response).to have_http_status(:ok)
    expect(doc.at_css("[data-worth-an-email]")).to be_nil
  end

  context "with a close date that is selling slowly" do
    before do
      listing = TicketListing.create!(show: show, status: "on_sale")
      listing.update_columns(created_at: 30.days.ago)
      listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 80)
    end

    it "is not drawn on the home, and still starts the email from the suggestion" do
      row = NewsletterSuggestions.new(org).rows.sole
      expect(row).to have_attributes(key: "slow-#{show.id}", start: "last_chance", show_id: show.id,
                                     cost_line: "It would go to 1 person and use 1 of your included email credits.")
      get manage_mailing_lists_path
      expect(doc.at_css("[data-worth-an-email]")).to be_nil
      expect(response.body).not_to include("Worth an email", "has plenty of seats left")

      post manage_follower_emails_path, params: { start: "last_chance", show_id: show.id, suggestion_key: "slow-#{show.id}" }
      email = org.follower_emails.newsletters.sole
      expect(email.suggestion_key).to eq("slow-#{show.id}")
      expect(email.blocks.map { |block| block["type"] }).to include("show")
      get manage_mailing_lists_path
      expect(doc.at_css("[data-worth-an-email]")).to be_nil
    end

    it "goes away with Not now" do
      post manage_newsletter_suggestion_dismiss_path, params: { key: "slow-#{show.id}" }
      expect(response).to redirect_to(manage_mailing_lists_path)
      follow_redirect!
      expect(doc.at_css("[data-worth-an-email]")).to be_nil
      expect(org.reload.newsletter_suggestions_dismissed).to eq([ "slow-#{show.id}" ])
    end
  end
end
