# frozen_string_literal: true

require "rails_helper"

# A show's own poster and wide image (Tim, 2026-11-30: "there are
# restrictions on the uploads on the productions one, but not on the shows
# one"). They are held to the organization's Poster and Wide image
# specification, as the production's are, and kept as they are chosen.
RSpec.describe "A show's own images", type: :request do
  let(:password) { "Password123!" }
  let(:manager) { create(:user, password: password) }
  let(:org) { create(:organization, owner: manager) }
  let(:production) { create(:production, organization: org, name: "Laugh-Along") }
  let(:location) { create(:location, organization: org) }
  let(:show) { production.shows.create!(event_type: "show", date_and_time: Time.zone.local(2027, 3, 5, 20, 0), location: location) }

  def sign_in(user)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    get manage_path
  end

  before do
    create(:organization_role, :manager, user: manager, organization: org)
    sign_in(manager)
  end

  describe "uploading" do
    it "keeps a poster of the right shape and size, and says how big it is" do
      post manage_show_image_path(production, show, "poster"), params: { file: asset_image(1080, 1440, name: "guest-night.png") }

      expect(response.parsed_body).to eq("ok" => true)
      expect(show.reload.poster).to be_attached

      get manage_edit_show_path(production, show)
      expect(response.body).to include("This show&#39;s own", "1080 × 1440, PNG. Added on", "Replace", "Download original")
    end

    it "refuses a poster of the wrong shape, and says why" do
      post manage_show_image_path(production, show, "poster"), params: { file: asset_image(1080, 1350, name: "guest-night.png") }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["message"]).to eq(
        'We couldn\'t use "guest-night.png". It is 1080 × 1350, which is taller than it is wide. ' \
        "This one needs to be tall (3:4), 1080 × 1440 or larger."
      )
      expect(show.reload.poster).not_to be_attached
    end

    it "refuses a wide image that is too small, and a file that isn't a picture" do
      post manage_show_image_path(production, show, "wide"), params: { file: asset_image(640, 360) }
      expect(response.parsed_body["message"]).to include("the right shape but too small", "at least 1280 × 720")

      post manage_show_image_path(production, show, "wide"), params: { file: fixture_file_upload("test_document.pdf", "application/pdf") }
      expect(response.parsed_body["message"]).to include("It is a PDF", "JPG, PNG, or WebP")
      expect(show.reload.wide_image).not_to be_attached
    end

    it "holds the file to the organization's own size for a poster" do
      AssetSpec.for(org).find { |spec| spec.builtin == "poster" }.update!(width: 1500, height: 2000)

      post manage_show_image_path(production, show, "poster"), params: { file: asset_image(1080, 1440) }
      expect(response.parsed_body["message"]).to include("at least 1500 × 2000")

      get manage_edit_show_path(production, show)
      expect(response.body).to include("3:4, at least 1500 × 2000. JPG or PNG.")
    end

    it "no longer takes a picture through the edit form's save" do
      patch manage_show_path(production, show), params: {
        show: { event_type: "show", date_and_time: show.date_and_time, poster: fixture_file_upload("test_image.png", "image/png"),
                wide_image: fixture_file_upload("test_image.png", "image/png") }
      }

      expect(show.reload.poster).not_to be_attached
      expect(show.wide_image).not_to be_attached
    end

    it "is the managers' only" do
      other = create(:user, password: password)
      create(:organization_role, user: other, organization: org, company_role: "viewer")
      delete signout_path
      sign_in(other)

      post manage_show_image_path(production, show, "poster"), params: { file: asset_image(1080, 1440) }
      expect(show.reload.poster).not_to be_attached
    end
  end

  describe "the section" do
    it "shows the production's pictures until the show has its own" do
      production.posters.create!(image: asset_image(1080, 1440), name: "Poster", is_primary: true)

      get manage_edit_show_path(production, show)

      expect(response.body).to include("Laugh-Along&#39;s", "To give this show its own: 3:4, at least 1080 × 1440. JPG or PNG.",
                                       "No wide image yet, here or on Laugh-Along", manage_show_image_path(production, show, "poster"))
      expect(response.body).not_to include('name="show[poster]"', 'name="show[wide_image]"', "event-image")
    end

    it "goes back to the production's picture" do
      production.posters.create!(image: asset_image(1080, 1440), name: "Poster", is_primary: true)
      post manage_show_image_path(production, show, "poster"), params: { file: asset_image(1080, 1440) }

      get manage_edit_show_path(production, show)
      expect(response.body).to include("Use Laugh-Along&#39;s poster?", "This show will use Laugh-Along&#39;s poster instead of its own.")

      delete manage_show_image_path(production, show, "poster")
      expect(response).to redirect_to(manage_edit_show_path(production, show, tab: 4))
      expect(flash[:notice]).to eq("This show now uses Laugh-Along's poster.")
      expect(show.reload.poster).not_to be_attached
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
      post manage_show_image_path(production, first, "poster"), params: { file: asset_image(1080, 1440) }
      expect(second.reload.poster).not_to be_attached

      get manage_edit_show_path(production, first)
      expect(response.body).to include("This poster is on Friday, March 5 only.", "Use it on every date in the series",
                                       "All 3 dates in the series, from March 5 to March 19, 2027, will use this poster.")

      endpoint = org.webhook_endpoints.create!(url: "https://example.com/hooks", events: [ "show.changed" ])
      post manage_show_image_series_path(production, first, "poster")

      expect(flash[:notice]).to eq("Every date in the series now uses this poster.")
      expect([ second, third ].map { |date| date.reload.poster.blob.id }).to all(eq(first.reload.poster.blob.id))
      expect(endpoint.webhook_deliveries.count).to eq(2)

      get manage_edit_show_path(production, first)
      expect(response.body).to include("Every date in the series uses this poster.")
      expect(response.body).not_to include("Use it on every date in the series")

      # One date going back to the production's leaves the others' file alone.
      delete manage_show_image_path(production, second, "poster")
      expect(first.reload.poster).to be_attached
      get manage_edit_show_path(production, first)
      expect(response.body).to include("This poster is on 2 of the 3 dates in the series.")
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
