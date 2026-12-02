# frozen_string_literal: true

require "rails_helper"

# The edit-show screen was reorganized into wizard-aligned tabs. These specs
# pin that the screen renders (both single and recurring shows) and that Save
# still writes each tab's fields.
RSpec.describe "Edit-show screen", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org) }
  let!(:location) { create(:location, organization: org) }
  let!(:show) do
    production.shows.create!(event_type: "show", date_and_time: 2.weeks.from_now, location: location)
  end

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  it "renders every regrouped tab" do
    get edit_manage_production_show_path(production, show)

    expect(response).to have_http_status(:ok)
    [ "Basic Information", "Schedule", "Location", "Visual Assets" ].each { |t| expect(response.body).to include(t) }
    # Casting and Public Listing are sections of their own, as on a production.
    expect(response.body).to include("Public Listing")
    expect(response.body).not_to include("Casting &amp; Visibility")
    expect(response.body).not_to include("Images, Links", "show_links")
    expect(response.body).to include("Danger Zone")
    # Event type is a row of radio pills (shared/radio_pills), not a <select>.
    expect(response.body).to include('name="show[event_type]"')
    expect(response.body).to include("Save Changes")
  end

  it "renders for a recurring show without error" do
    group_id = SecureRandom.uuid
    3.times do |i|
      production.shows.create!(event_type: "show", date_and_time: (i + 2).weeks.from_now,
                               location: location, recurrence_group_id: group_id, recurrence_pattern: "weekly")
    end
    recurring = production.shows.where(recurrence_group_id: group_id).first

    get edit_manage_production_show_path(production, recurring)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("recurring")
  end

  # The organization's website shows a date's own art (Tim, 2026-11-30:
  # "changing a show image should fire a webhook").
  it "tells the organization's servers when the date's poster is put on and when it's taken off" do
    endpoint = org.webhook_endpoints.create!(url: "https://example.com/hooks", events: [ "show.changed" ])
    changed = -> { endpoint.webhook_deliveries.order(:id).map { |d| d.payload.dig("data", "changed") } }

    poster = AssetSpec.for(org).find { |spec| spec.builtin == "poster" }
    post manage_show_asset_path(production, show, poster.id), params: { file: asset_image(1080, 1440) }
    expect(show.reload.poster).to be_attached
    expect(changed.call.size).to eq(1)
    expect(changed.call.last).to include("poster")

    delete manage_show_asset_path(production, show, poster.id)
    expect(show.reload.poster).not_to be_attached
    expect(changed.call.size).to eq(2)
    expect(changed.call.last).to eq([ "poster" ])
  end

  it "saves fields from the reorganized tabs" do
    patch manage_production_show_path(production, show), params: {
      show: {
        event_type: "rehearsal",
        secondary_name: "Understudy Night",
        notes: "Bring scripts",
        casting_enabled: "1",
        date_and_time: show.date_and_time
      }
    }

    show.reload
    expect(show.event_type).to eq("rehearsal")
    expect(show.secondary_name).to eq("Understudy Night")
    expect(show.notes).to eq("Bring scripts")
    expect(show.casting_enabled).to be(true)
  end
end
