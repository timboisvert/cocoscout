# frozen_string_literal: true

require "rails_helper"

# An account can have several profiles (stage names), each edited at
# /profile/<id>. Two of the editor's controls named no profile and so always
# changed the default one: each section's "Show on profile" switch, and
# choosing the main headshot.
RSpec.describe "Editing a second profile", type: :request do
  let(:password) { "Password123!" }
  let(:user) { create(:user, password: password) }
  let!(:default_profile) { create(:person, name: "Dana Morris", user: user, email: user.email_address) }
  let!(:stage_profile) { create(:person, name: "Lady Midnight", user: user, email: user.email_address) }

  before do
    user.set_default_person!(default_profile)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  it "points each section's switch at the profile on the page" do
    get edit_profile_section_path(stage_profile, "about")

    expect(response).to have_http_status(:ok)
    urls = Nokogiri::HTML(response.body).css('[data-controller~="visibility-toggle"]').map { |node| node["data-visibility-toggle-url-value"] }
    expect(urls).not_to be_empty
    expect(urls).to all(eq(update_profile_visibility_path(id: stage_profile.id)))
  end

  it "saves a section's switch to the profile it names, and to the default one when it names none" do
    patch update_profile_visibility_path(id: stage_profile.id), params: { field: "bio_visible", value: "0" }, as: :json

    expect(response).to have_http_status(:ok)
    expect(stage_profile.reload.bio_visible).to be(false)
    expect(default_profile.reload.bio_visible).to be(true)

    patch update_profile_visibility_path, params: { field: "videos_visible", value: "0" }, as: :json

    expect(default_profile.reload.videos_visible).to be(false)
    expect(stage_profile.reload.videos_visible).to be(true)
  end

  it "never saves a switch to someone else's profile" do
    stranger = create(:person, name: "Somebody Else")

    patch update_profile_visibility_path(id: stranger.id), params: { field: "bio_visible", value: "0" }, as: :json

    expect(stranger.reload.bio_visible).to be(true)
    expect(default_profile.reload.bio_visible).to be(true)
  end

  describe "the main headshot" do
    let!(:first) { create(:profile_headshot, :with_image, profileable: stage_profile, position: 0) }
    let!(:second) { create(:profile_headshot, :with_image, profileable: stage_profile, position: 1) }

    it "can be chosen on a second profile" do
      expect(first.reload.is_primary).to be(true)

      patch set_primary_headshot_path(second), headers: { "Accept" => "text/vnd.turbo-stream.html" }

      expect(response).to have_http_status(:ok)
      expect(second.reload.is_primary).to be(true)
      expect(first.reload.is_primary).to be(false)
    end

    it "can't be chosen on someone else's profile" do
      stranger = create(:person, name: "Somebody Else")
      create(:profile_headshot, :with_image, profileable: stranger, position: 0)
      theirs = create(:profile_headshot, :with_image, profileable: stranger, position: 1)

      patch set_primary_headshot_path(theirs), headers: { "Accept" => "text/vnd.turbo-stream.html" }

      expect(response).to have_http_status(:not_found)
      expect(theirs.reload.is_primary).to be(false)
    end
  end

  it "saves a group's switch for a second profile's group" do
    membership = create(:group_membership, group: create(:group), person: stage_profile, show_on_profile: true)

    patch toggle_group_visibility_profile_path, params: { membership_id: membership.id, show_on_profile: false }, as: :json

    expect(response).to have_http_status(:ok)
    expect(membership.reload.show_on_profile).to be(false)
  end
end
