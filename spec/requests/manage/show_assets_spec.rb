# frozen_string_literal: true

require "rails_helper"

# A show's Visual Assets (Tim, 2026-11-30: "there are restrictions on the
# uploads on the productions one, but not on the shows one"; 2026-12-01:
# "solve the page in a way like we've done on ticketing, with overrides at
# the show level"). Every item on the organization's list is there, the
# pictures and the written items; a date uses its production's unless it has
# its own, and a picture of its own is held to the item's specification.
RSpec.describe "A show's own visual assets", type: :request do
  let(:password) { "Password123!" }
  let(:manager) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, owner: manager) }
  let(:production) { create(:production, organization: org, name: "Laugh-Along") }
  let(:location) { create(:location, organization: org) }
  let(:show) { production.shows.create!(event_type: "show", date_and_time: Time.zone.local(2027, 3, 5, 20, 0), location: location) }
  let!(:eventbrite) do
    AssetSpec.for(org)
    org.asset_specs.create!(name: "EventBrite", kind: "image", width: 2160, height: 1080, formats: %w[jpg png], position: 5, required: false,
                            used_for: "Selling tickets on EventBrite")
  end
  let!(:blurb) { org.asset_specs.create!(name: "Short blurb", kind: "text", max_length: 140, position: 6) }

  def builtin(key) = AssetSpec.for(org).find { |spec| spec.builtin == key }
  def asset_path(spec, date = show) = manage_show_asset_path(production, date, spec.id)

  def sign_in(user)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    get manage_path
  end

  before do
    create(:organization_role, :manager, user: manager, organization: org)
    sign_in(manager)
  end

  describe "the section" do
    it "has a box for every item on the organization's list, each with the one override switch" do
      production.posters.create!(image: asset_image(1080, 1440), name: "Poster", is_primary: true)
      production.update!(tagline: "Sing along, laugh along")

      get manage_edit_show_path(production, show)

      body = response.body
      expect(body).to include("Every picture and written item on", "Poster", "Wide image", "EventBrite", "Tagline", "Show description", "Short blurb")
      expect(body.scan("data-override-line").size).to eq(4) # the three pictures and the blurb; the tagline and description need a ticket page
      expect(body).to include("Laugh-Along&#39;s poster</a>", "Laugh-Along&#39;s EventBrite</a>", "for this date")
      expect(body).to include("This show uses Laugh-Along&#39;s poster.", "Laugh-Along has no EventBrite yet, and neither does this show.",
                              "3:4, at least 1080 × 1440. JPG or PNG. Up to 10 MB.", "2:1, at least 2160 × 1080. JPG or PNG.")
      expect(body).to include("Sing along, laugh along", asset_path(builtin("poster")), asset_path(eventbrite))
      expect(body).not_to include('name="show[poster]"', 'name="show[wide_image]"', "event-image")
    end

    it "says why a date has no tagline of its own only where there is a box office" do
      get manage_edit_show_path(production, show)
      expect(response.body).not_to include("once it is on your box office", "A date can have its own")

      TicketingProfile.for(org).update!(enabled: true, slug: "laughalong")
      get manage_edit_show_path(production, show)
      expect(response.body).to include("A date can have its own tagline once it is on your box office, and this date isn't.")
    end
  end

  describe "a picture" do
    it "keeps a poster of the right shape and size, and says how big it is and who added it" do
      manager.person.update!(name: "Mia Manager")
      post asset_path(builtin("poster")), params: { file: asset_image(1080, 1440, name: "guest-night.png") }

      expect(response.parsed_body).to eq("ok" => true)
      expect(show.reload.poster).to be_attached
      expect(show.show_assets.sole).to have_attributes(width: 1080, height: 1440, last_change: "added", uploaded_by_user: manager)

      get manage_edit_show_path(production, show)
      expect(response.body).to include("This show's own. 1080 × 1440, PNG. Added by Mia Manager today at", "Replace", "Download original")
    end

    it "names nobody for a picture that arrived some other way since" do
      manager.person.update!(name: "Mia Manager")
      post asset_path(builtin("poster")), params: { file: asset_image(1080, 1440) }
      travel_to(3.days.from_now) { show.reload.poster.attach(asset_image(1200, 1600, name: "linked.png")) }

      get manage_edit_show_path(production, show)
      expect(response.body).to include("This show's own.", "PNG. Added on")
      expect(response.body).not_to include("Added by Mia Manager")
    end

    it "refuses a poster of the wrong shape, and says why" do
      post asset_path(builtin("poster")), params: { file: asset_image(1080, 1350, name: "guest-night.png") }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["message"]).to eq(
        'We couldn\'t use "guest-night.png". It is 1080 × 1350, which is taller than it is wide. ' \
        "This one needs to be tall (3:4), 1080 × 1440 or larger."
      )
      expect(show.reload.poster).not_to be_attached
      expect(show.show_assets).to be_empty
    end

    it "refuses a wide image that is too small, and a file that isn't a picture" do
      post asset_path(builtin("wide")), params: { file: asset_image(640, 360) }
      expect(response.parsed_body["message"]).to include("the right shape but too small", "at least 1280 × 720")

      post asset_path(builtin("wide")), params: { file: fixture_file_upload("test_document.pdf", "application/pdf") }
      expect(response.parsed_body["message"]).to include("It is a PDF", "JPG, PNG, or WebP")
      expect(show.reload.wide_image).not_to be_attached
    end

    it "holds the file to the organization's own size for a poster" do
      builtin("poster").update!(width: 1500, height: 2000)

      post asset_path(builtin("poster")), params: { file: asset_image(1080, 1440) }
      expect(response.parsed_body["message"]).to include("at least 1500 × 2000")

      get manage_edit_show_path(production, show)
      expect(response.body).to include("3:4, at least 1500 × 2000. JPG or PNG.")
    end

    it "keeps a date's own file for one of the organization's own sizes, and gives it back" do
      post asset_path(eventbrite), params: { file: asset_image(1080, 1080) }
      expect(response.parsed_body["message"]).to include("which is square", "wide (2:1), 2160 × 1080 or larger")

      post asset_path(eventbrite), params: { file: asset_image(2160, 1080) }
      expect(response.parsed_body).to eq("ok" => true)
      expect(show.show_assets.sole.file).to be_attached
      expect(production.production_assets).to be_empty

      get manage_edit_show_path(production, show)
      expect(response.body).to include("This show's own. 2160 × 1080, PNG.", "Remove this show&#39;s EventBrite?")

      # The production's tab counts it among the dates with images of their own.
      get edit_manage_production_path(production, tab: 1)
      expect(response.body).to include("1 show or event uses an image of its own", "Own EventBrite")

      delete asset_path(eventbrite)
      expect(flash[:notice]).to eq("This show no longer has its own EventBrite.")
      expect(show.show_assets.reload).to be_empty
    end

    it "goes back to the production's poster" do
      production.posters.create!(image: asset_image(1080, 1440), name: "Poster", is_primary: true)
      post asset_path(builtin("poster")), params: { file: asset_image(1080, 1440) }

      get manage_edit_show_path(production, show)
      expect(response.body).to include("Use Laugh-Along&#39;s poster?", "This show will use Laugh-Along&#39;s poster instead of its own.")

      delete asset_path(builtin("poster"))
      expect(response).to redirect_to(manage_edit_show_path(production, show, tab: 4))
      expect(flash[:notice]).to eq("This show now uses Laugh-Along's poster.")
      expect(show.reload.poster).not_to be_attached
      expect(show.show_assets).to be_empty
    end

    it "no longer takes a picture through the edit form's save" do
      patch manage_show_path(production, show), params: {
        show: { event_type: "show", date_and_time: show.date_and_time, poster: fixture_file_upload("test_image.png", "image/png"),
                wide_image: fixture_file_upload("test_image.png", "image/png") }
      }

      expect(show.reload.poster).not_to be_attached
      expect(show.wide_image).not_to be_attached
    end

    it "is the managers' only, and only for items on this organization's list" do
      elsewhere = create(:organization).asset_specs.create!(name: "Theirs", kind: "image", width: 100, height: 100, formats: %w[png])
      post asset_path(elsewhere), params: { file: asset_image(100, 100) }
      expect(response).to have_http_status(:not_found)

      other = create(:user, password: password)
      create(:organization_role, user: other, organization: org, company_role: "viewer")
      delete signout_path
      sign_in(other)

      post asset_path(builtin("poster")), params: { file: asset_image(1080, 1440) }
      expect(show.reload.poster).not_to be_attached
    end
  end

  describe "a written item" do
    it "keeps a date's own words for one of the organization's own items, and drops them when its switch is off" do
      ProductionAssets.new(production).store_text!(blurb, "Six comics, one mic.")

      patch asset_path(blurb), params: { text: "Tonight only: seven comics." }
      expect(flash[:notice]).to eq("This show has its own Short blurb.")
      expect(show.show_assets.sole.text_value).to eq("Tonight only: seven comics.")

      get manage_edit_show_path(production, show)
      expect(response.body).to include("Tonight only: seven comics.", 'placeholder="Six comics, one mic."', "Leave it empty to use Laugh-Along&#39;s.")

      # Switched off, the box's field is disabled and sends no words.
      patch asset_path(blurb)
      expect(flash[:notice]).to eq("This show now uses Laugh-Along's Short blurb.")
      expect(show.show_assets.reload).to be_empty
    end

    context "on a date with a ticket page" do
      let!(:listing) do
        TicketingProfile.for(org).update!(enabled: true, slug: "laughalong")
        TicketListing.create!(show: show, status: "on_sale").tap { |l| l.ticket_tiers.create!(name: "General", price_cents: 2_000) }
      end

      it "writes the tagline and the description to the ticket page, and tells the organization's servers" do
        production.update!(tagline: "Sing along, laugh along")
        endpoint = org.webhook_endpoints.create!(url: "https://example.com/hooks", events: [ "show.changed" ])

        get manage_edit_show_path(production, show)
        expect(response.body.scan("data-override-line").size).to eq(6)
        expect(response.body).to include("Laugh-Along&#39;s tagline</a>", 'placeholder="Sing along, laugh along"')

        patch asset_path(builtin("tagline")), params: { text: "With special guest Dana Whitfield" }
        expect(listing.reload.tagline).to eq("With special guest Dana Whitfield")
        patch asset_path(builtin("description")), params: { text: "<div>One night only, with <strong>Dana</strong>.</div>" }
        expect(listing.reload.description.to_plain_text).to eq("One night only, with Dana.")
        expect(endpoint.webhook_deliveries.order(:id).map { |d| d.payload.dig("data", "changed") }).to eq([ [ "tagline" ], [ "description" ] ])

        # The same words the date's ticketing Page settings shows, and back again.
        get manage_edit_show_path(production, show)
        expect(response.body).to include("With special guest Dana Whitfield", "One night only, with")
        patch asset_path(builtin("tagline"))
        expect(listing.reload.tagline).to be_nil
        patch asset_path(builtin("description"), show), params: { text: "<div><br></div>" }
        expect(listing.reload.description).to be_blank
      end
    end

    it "has nowhere to say a date's own tagline without a ticket page" do
      patch asset_path(builtin("tagline")), params: { text: "With special guest Dana Whitfield" }
      expect(flash[:alert]).to eq("This show can't have its own tagline.")
      expect(show.show_assets).to be_empty
    end
  end

  describe "the Tagline, built in" do
    it "is on every organization's list, optional, just before the Show description" do
      texts = AssetSpec.for(org).select(&:text?)
      expect(texts.map(&:name).first(2)).to eq([ "Tagline", "Show description" ])
      expect(builtin("tagline")).to have_attributes(required: false, max_length: 150, kind: "text")
      expect(builtin("tagline").update(max_length: 400)).to be(false)
    end

    it "is the production's tagline, whoever writes it" do
      assets = ProductionAssets.new(production)
      expect(assets.store_text!(builtin("tagline"), "Sing along,   laugh along")).to be(true)
      expect(production.reload.tagline).to eq("Sing along, laugh along")
      expect(ProductionAssets.new(production).item(builtin("tagline")).text).to eq("Sing along, laugh along")

      get edit_manage_production_path(production, tab: 1)
      expect(response.body).to include("Sing along, laugh along", "This is the production&#39;s tagline.")
    end
  end

  describe "a date in a series" do
    let(:group) { SecureRandom.uuid }
    let!(:dates) do
      3.times.map do |i|
        production.shows.create!(event_type: "show", date_and_time: Time.zone.local(2027, 3, 5 + (7 * i), 20, 0), location: location,
                                 recurrence_group_id: group, recurrence_pattern: "weekly")
      end
    end

    it "puts an upload on the one date, then on every date when told to" do
      first, second, third = dates
      poster = builtin("poster")
      post asset_path(poster, first), params: { file: asset_image(1080, 1440) }
      expect(second.reload.poster).not_to be_attached

      get manage_edit_show_path(production, first)
      expect(response.body).to include("This poster is on Friday, March 5 only.", "Use it on every date in the series",
                                       "All 3 dates in the series, from March 5 to March 19, 2027, will use this poster.")

      endpoint = org.webhook_endpoints.create!(url: "https://example.com/hooks", events: [ "show.changed" ])
      post manage_show_asset_series_path(production, first, poster.id)

      expect(flash[:notice]).to eq("Every date in the series now uses this poster.")
      expect([ second, third ].map { |date| date.reload.poster.blob.id }).to all(eq(first.reload.poster.blob.id))
      expect(endpoint.webhook_deliveries.count).to eq(2)

      get manage_edit_show_path(production, first)
      expect(response.body).to include("Every date in the series uses this poster.")
      expect(response.body).not_to include("Use it on every date in the series")

      # One date going back to the production's leaves the others' file alone.
      delete asset_path(poster, second)
      expect(first.reload.poster).to be_attached
      get manage_edit_show_path(production, first)
      expect(response.body).to include("This poster is on 2 of the 3 dates in the series.")
    end

    it "shares one of the organization's own sizes the same way" do
      first, second, third = dates
      post asset_path(eventbrite, first), params: { file: asset_image(2160, 1080) }
      post manage_show_asset_series_path(production, first, eventbrite.id)

      blob = first.show_assets.sole.file.blob
      expect([ second, third ].map { |date| date.show_assets.sole.file.blob.id }).to all(eq(blob.id))
      get manage_edit_show_path(production, third)
      expect(response.body).to include("Every date in the series uses this EventBrite.")
    end
  end

  describe "the other ways a poster used to arrive" do
    it "points the show page's Add poster at Visual Assets" do
      get manage_show_path(production, show)

      expect(response.body).to include("Add poster", manage_edit_show_path(production, show, tab: 4))
      expect(response.body).not_to include("poster-upload", "upload_poster")
    end

    it "holds the new production's poster to the same size" do
      post manage_productions_wizard_save_name_path, params: { name: "Fourth Wall", genre: "improv" }

      post manage_productions_wizard_save_poster_path, params: { poster: asset_image(800, 800, name: "square.png") }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("which is square", "tall (3:4), 1080 × 1440 or larger")

      post manage_productions_wizard_save_poster_path, params: { poster: asset_image(1080, 1440) }
      expect(response).to redirect_to(manage_productions_wizard_casting_path)
    end
  end
end
