# frozen_string_literal: true

require "rails_helper"

# Tim, 2026-12-21: a show's ticket page with no dates on sale offers the
# organization's newsletter when it has one.
RSpec.describe "A show's ticket page with no dates on sale", type: :request, landing: false do
  let!(:organization) { create(:organization, :pro, name: "Stars and Garters") }
  let!(:production) { create(:production, organization: organization, name: "Secret Third Thing") }
  let(:profile) { TicketingProfile.for(organization).tap { |one| one.update!(enabled: true) } }
  let(:page) { tickets_event_path(org: profile.slug, event: production.ticket_page_key) }

  def newsletters(used)
    allow(OpenSections).to receive(:own_things?).and_call_original
    allow(OpenSections).to receive(:own_things?).with(organization, :mailing_lists).and_return(used)
  end

  it "offers the newsletter, and answers on the same page" do
    newsletters(true)
    get page
    expect(response).to have_http_status(:ok)
    box = Nokogiri::HTML(response.body).at_css("[data-page-follow]")
    expect(response.body).to include("No dates on sale right now.")
    expect(box.text.squish).to include("Get news from Stars and Garters")
    expect(box.at_css("input[name='event']")["value"]).to eq(production.ticket_page_key)

    post tickets_page_follow_path(org: profile.slug), params: { email: "fan@example.com", event: production.ticket_page_key }
    expect(response).to redirect_to(tickets_event_path(org: profile.slug, event: production.ticket_page_key, follow: "sent", anchor: "follow"))
    follow_redirect!
    expect(Nokogiri::HTML(response.body).at_css("[data-page-follow]").text).to include("fan@example.com")
  end

  it "offers nothing when the organization has no newsletter" do
    newsletters(false)
    get page
    expect(response.body).to include("No dates on sale right now.")
    expect(response.body).not_to include("data-page-follow")
  end
end
