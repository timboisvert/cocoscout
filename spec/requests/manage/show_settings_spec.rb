# frozen_string_literal: true

require "rails_helper"

# A show's Settings beside its production's (Tim, 2026-12-01: "I want you
# to help me track the difference between what's on a production, like the
# edit production, and the edit show ... both contract based ones and first
# party ones"). The two side lists share their groups and order; a date's
# own tagline and description are set under its name, as a production's
# are; and a date under a contract has a way in, and Settings that say what
# is the contract's.
RSpec.describe "A show's Settings", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, owner: owner) }
  let(:location) { create(:location, organization: org) }

  before do
    create(:organization_role, :manager, user: owner, organization: org)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  describe "of the organization's own" do
    let(:production) { create(:production, organization: org, name: "Laugh-Along", tagline: "Sing along, laugh along", description: "Carols and comics.") }
    let(:show) { production.shows.create!(event_type: "show", date_and_time: Time.zone.local(2027, 3, 5, 20, 0), location: location) }

    it "has the production's groups, in the production's order" do
      get manage_edit_show_path(production, show)
      sections = Nokogiri::HTML(response.body).css("[data-tabs-target='tab'], [data-index]").map { |node| node.text.squish }.uniq
      order = %w[Basic\ Information Schedule Location Visual\ Assets Linked\ Events Casting Tickets Public\ Listing Danger\ Zone]
      expect(sections.select { |name| order.any? { |label| name.start_with?(label) } }.map { |name| order.find { |label| name.start_with?(label) } }.uniq).to eq(order)
      expect(response.body).not_to include("Casting &amp; Visibility")
      # The type is one row of pills, the chosen one's line under it (shared/radio_pills).
      expect(response.body).to include('data-controller="radio-pills"', 'data-description="A performance for an audience"')
      expect(Nokogiri::HTML(response.body).at("[data-radio-pills-target='hint']").text).to eq("A performance for an audience")
      expect(ApplicationController.helpers.show_edit_tabs(show, owner)).to eq(%i[basic schedule location visual_assets linked accessibility casting tickets services public_listing danger_zone])
    end

    it "sets the date's own tagline and description under its name, and puts it back on the production's" do
      get manage_edit_show_path(production, show)
      words = Nokogiri::HTML(response.body).css("[data-show-words]")
      expect(words.map { |box| box["data-show-words"] }).to eq(%w[tagline description])
      expect(response.body).to include("Laugh-Along&#39;s tagline</a>", 'placeholder="Sing along, laugh along"', 'placeholder="Carols and comics."')

      patch manage_show_path(production, show), params: { show: { event_type: "show", own_tagline: "1", tagline: "  With special guest   Dana ",
                                                                    own_description: "1", description: "<div>One night only.</div>" } }
      expect(show.reload).to have_attributes(tagline: "With special guest Dana", effective_tagline: "With special guest Dana")
      expect(show.description.to_plain_text).to eq("One night only.")
      expect(show.effective_description.to_plain_text).to eq("One night only.")

      # A save from another section sends neither switch and leaves the words alone.
      patch manage_show_path(production, show), params: { show: { event_type: "show", notes: "Bring water." } }
      expect(show.reload.tagline).to eq("With special guest Dana")

      # Switched off, the fields are disabled: only the switches' "0" arrives.
      patch manage_show_path(production, show), params: { show: { event_type: "show", own_tagline: "0", own_description: "0" } }
      expect(show.reload.tagline).to be_nil
      expect(show.description).to be_blank
      expect(show.effective_tagline).to eq("Sing along, laugh along")
      expect(show.effective_description.to_plain_text).to eq("Carols and comics.")
    end

    it "says the date's own description on its ticket page, on the box office or not" do
      TicketingProfile.for(org).update!(enabled: true, slug: "laughalong")
      show.update!(description: "<div>One night only.</div>")
      listing = TicketListing.create!(show: show, status: "on_sale").tap { |l| l.ticket_tiers.create!(name: "General", price_cents: 2_000) }

      expect(listing.effective_description.to_plain_text).to eq("One night only.")
      get manage_edit_ticket_listing_path(listing, section: "page")
      expect(response.body).to include("its Settings, under Basic Information")
    end

    it "keeps the buttons a date of its own has on its page" do
      get manage_show_path(production, show)
      expect(response.body).to include("Edit Show", "Duplicate Show", "Transfer Show")
      expect(response.body).not_to include("data-contract-date-manage")
    end
  end

  describe "under a contract" do
    let(:production) { create(:production, organization: org, name: "The Weirdo Show", production_type: "third_party", tagline: "Strange hour") }
    let(:at) { 3.weeks.from_now.change(hour: 19, min: 0) }
    let(:contract) { create(:contract, :active, organization: org, production: production, contractor_name: "Weirdo Productions") }
    let!(:show) do
      rental = create(:space_rental, contract: contract, location: location, starts_at: at, ends_at: at + 3.hours)
      create(:show, production: production, space_rental: rental, location: location, date_and_time: at, duration_minutes: 120, event_type: "show")
    end

    it "has a way into its Settings from its page, and the one way to cancel or move it" do
      get manage_show_path(production, show)

      box = Nokogiri::HTML(response.body).at("[data-contract-date-manage]")
      expect(box.text.squish).to include("Manage Show", "Edit Show", "Cancel or move this date")
      expect(box.to_html).to include(manage_edit_show_path(production, show), manage_new_date_change_path(production, show))
      expect(box.text).not_to include("Duplicate", "Transfer")
    end

    it "has no Casting or Public Listing section, as its production has none" do
      expect(ApplicationController.helpers.show_edit_tabs(show, owner)).to eq(%i[basic schedule location visual_assets linked accessibility tickets services danger_zone])

      get manage_edit_show_path(production, show)
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("Cast this show", "public listing")
    end

    it "says what is the contract's, and keeps the date's own words its own" do
      get manage_edit_show_path(production, show)
      html = Nokogiri::HTML(response.body)

      expect(html.at("[data-show-contract-note]").text.squish).to include(
        "The Weirdo Show's own name, tagline, and description change through the contract with Weirdo Productions.", "Change in the contract"
      )
      expect(html.at("[data-show-contract-note]").to_html).to include(amend_basics_manage_contract_path(contract))
      expect(html.at("[data-show-contract-time]").text.squish).to eq("This date is under the contract with Weirdo Productions, so moving it changes the booking too.")
      expect(html.at("[data-show-contract-room]").text.squish).to include(location.name, "Booked by the contract with Weirdo Productions.", "Move this date")
      expect(html.at("[data-show-contract-room]").to_html).to include(manage_move_contract_date_path(contract.id, show))
      expect(response.body).not_to include('name="show[location_id]"', "Move to another production")
      expect(response.body).to include('name="show[tagline]"', 'placeholder="Strange hour"', "Override")

      patch manage_show_path(production, show), params: { show: { event_type: "show", own_tagline: "1", tagline: "Halloween edition" } }
      expect(show.reload).to have_attributes(tagline: "Halloween edition", location_id: location.id)
      expect(production.reload.tagline).to eq("Strange hour")
    end
  end
end
