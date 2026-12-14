# frozen_string_literal: true

require "rails_helper"

# A discount code limited to some ticket types (Tim, 2026-12-14: 25% off
# single tickets for a group, and not the family bundle, which is already
# cheaper per seat). The code's form has a third toggle that lists the ticket
# types of the production or the date; checkout already took the limit (a
# contract's codes use it), and a date's copy of a production's type counts
# as that type.
RSpec.describe "A discount code limited to some ticket types", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, email_address: "owner@sg.example", password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:production) { create(:production, organization: org, name: "Bright Star Circus") }
  let(:setup) { ProductionTicketing.for(production).tap(&:save!) }
  let!(:single) { setup.ticket_tiers.create!(name: "General Admission for 1", price_cents: 2_000, quantity: 60, position: 0) }
  let!(:family) { setup.ticket_tiers.create!(name: "General Admission for 4", price_cents: 7_000, admits: 4, bundle_of: single, position: 1) }
  let(:show) { create(:show, production: production, date_and_time: 6.days.from_now.change(hour: 12)) }
  let!(:listing) { TicketListing.create!(show: show, status: "on_sale", inherits_tiers: true).tap { |l| ProductionTicketingSync.sync!(l, setup) } }
  let(:single_here) { listing.ticket_tiers.find_by!(source_tier_id: single.id) }
  let(:family_here) { listing.ticket_tiers.find_by!(source_tier_id: family.id) }

  before do
    create(:organization_role, :manager, user: owner, organization: org)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  def add_code(**fields)
    post manage_production_ticketing_codes_path(production),
         params: { ticket_discount_code: { code: "ada25", kind: "percent", amount: "25", limit_uses: "1", max_uses: "20" }.merge(fields) }
  end

  describe "on a production's Discount codes" do
    it "lists the production's ticket types behind a toggle, and saves the ones ticked" do
      get manage_edit_production_ticketing_path(production, section: "codes")
      types = Nokogiri::HTML(response.body).at_css("#add-code-modal [data-code-types]")
      expect(types.text.squish).to include("Limit it to some ticket types", "The code works on every ticket type.", "The code only takes money off:",
                                           "General Admission for 1 · $20.00", "General Admission for 4 · $70.00 · admits 4")
      expect(types.css("input[type=checkbox][name='ticket_discount_code[ticket_tier_ids][]']").map { |box| [ box["value"], box["checked"], box["class"].include?("accent-pink-500") ] })
        .to eq([ [ single.id.to_s, nil, true ], [ family.id.to_s, nil, true ] ])

      add_code(limit_types: "1", ticket_tier_ids: [ single.id.to_s ])
      code = org.ticket_discount_codes.sole
      expect(code).to have_attributes(code: "ADA25", percent: 25, max_uses: 20, ticket_tier_ids: [ single.id ], production: production)
      expect([ code.types_words, code.terms_words ]).to eq([ "General Admission for 1 only", "25% off, General Admission for 1 only" ])
      expect(code.buyer_sentence).to eq("Your code ADA25 takes 25% off. It works on General Admission for 1 only.")

      # Its row says so, and Edit comes back with the type ticked.
      get manage_edit_production_ticketing_path(production, section: "codes")
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("[data-code-types-words]").text).to eq(" · General Admission for 1 only")
      edit = doc.at_css("#edit-code-#{code.id} [data-code-types]")
      expect(edit.css("input[name='ticket_discount_code[ticket_tier_ids][]'][checked]").map { |box| box["value"] }).to eq([ single.id.to_s ])
      expect(edit.at_css("input[type=checkbox][name='ticket_discount_code[limit_types]']")["checked"]).not_to be_nil
    end

    it "works on every type again when the toggle is turned off, and refuses the toggle on with nothing ticked" do
      add_code(limit_types: "1", ticket_tier_ids: [ single.id.to_s ])
      code = org.ticket_discount_codes.sole

      patch manage_production_ticketing_code_path(production, code_id: code.id),
            params: { ticket_discount_code: { code: "ada25", kind: "percent", amount: "25", limit_types: "0", ticket_tier_ids: [ single.id.to_s ] } }
      expect(code.reload).to have_attributes(ticket_tier_ids: [], types_words: nil)
      expect(code.buyer_sentence).to eq("Your code ADA25 takes 25% off.")

      patch manage_production_ticketing_code_path(production, code_id: code.id),
            params: { ticket_discount_code: { code: "ada25", kind: "percent", amount: "25", limit_types: "1" } }
      expect(flash[:alert]).to eq("Choose the ticket types the code works on")
      expect(code.reload.ticket_tier_ids).to eq([])
    end

    it "keeps only the production's own ticket types" do
      other = ProductionTicketing.for(create(:production, organization: org, name: "Our Town")).tap(&:save!)
      theirs = other.ticket_tiers.create!(name: "Balcony", price_cents: 1_000, quantity: 10)

      add_code(limit_types: "1", ticket_tier_ids: [ theirs.id.to_s, single_here.id.to_s ])
      expect(flash[:alert]).to eq("Choose the ticket types the code works on")
      expect(org.ticket_discount_codes).to be_empty

      add_code(limit_types: "1", ticket_tier_ids: [ theirs.id.to_s, family.id.to_s ])
      expect(org.ticket_discount_codes.sole.ticket_tier_ids).to eq([ family.id ])
    end

    it "has no toggle when there is one ticket type to choose from" do
      family.destroy!
      get manage_edit_production_ticketing_path(production, section: "codes")
      expect(response.body).not_to include("Limit it to some ticket types")
    end
  end

  describe "on a date's own codes" do
    it "lists the date's ticket types and saves the date's own" do
      get manage_edit_ticket_listing_path(listing, section: "codes")
      boxes = Nokogiri::HTML(response.body).css("#add-code-modal [data-code-types] input[name='ticket_discount_code[ticket_tier_ids][]']")
      expect(boxes.map { |box| box["value"] }).to eq([ single_here.id.to_s, family_here.id.to_s ])

      post manage_ticket_listing_codes_path(listing),
           params: { ticket_discount_code: { code: "today", kind: "fixed", amount: "5", limit_types: "1", ticket_tier_ids: [ single_here.id.to_s, single.id.to_s ] } }
      code = listing.ticket_discount_codes.sole
      expect(code.ticket_tier_ids).to eq([ single_here.id ])
      expect(code.buyer_sentence).to eq("Your code TODAY takes $5.00 off each ticket. It works on General Admission for 1 only.")
    end
  end

  describe "for the buyer" do
    let!(:code) { org.ticket_discount_codes.create!(production: production, code: "ADA25", kind: "percent", percent: 25, ticket_tier_ids: [ single.id ]) }

    it "takes the discount off the single tickets and leaves the bundle at its price" do
      order = TicketCheckout.start!(listing: listing, quantities: { single_here.id.to_s => 2, family_here.id.to_s => 1 }, code: "ada25")
      expect([ order.subtotal_cents, order.discount_cents, order.ticket_discount_code ]).to eq([ 11_000, 1_000, code ])
    end

    it "says which ticket type the code works on, and marks only that type's price" do
      get tickets_event_path(org: "starsandgarters", event: listing.slug, code: "ada25")
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("[data-ticket-picker-target='codeNote']").text).to eq("Your code ADA25 takes 25% off. It works on General Admission for 1 only.")
      expect(doc.at_css("[data-applied-code]").text.squish).to include("ADA25 · 25% off, General Admission for 1 only")
      rows = doc.css("[data-ticket-picker-target='row']").to_h { |row| [ row["data-name"], row["data-off"] ] }
      expect(rows).to eq("General Admission for 1" => "500", "General Admission for 4" => nil)
    end

    it "turns the code away on a date that has none of its ticket types" do
      own = TicketListing.create!(show: create(:show, production: production, date_and_time: 13.days.from_now.change(hour: 12)), status: "on_sale")
      balcony = own.ticket_tiers.create!(name: "Balcony", price_cents: 1_500, quantity: 20)
      expect(code.applies_to?(own)).to be(true)
      expect(code.covers_a_type_on?(own)).to be(false)
      expect { TicketCheckout.start!(listing: own, quantities: { balcony.id.to_s => 2 }, code: "ada25") }
        .to raise_error(TicketCheckout::Error, "That code doesn't work for this show.")
    end

    it "names the limit beside the ticket link for the people the code is shared with" do
      expect(ApplicationController.render(partial: "shared/ticketing/shared_codes", locals: { codes: [ code ] }).squish)
        .to include("ADA25", "(25% off, General Admission for 1 only)")
    end
  end
end
