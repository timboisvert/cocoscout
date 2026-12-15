# frozen_string_literal: true

require "rails_helper"

# A person joins a group by invitation. The profile editor once had a search
# of every group with a Join button; the page lost it, but its two addresses
# kept answering, so anyone signed in could list every group and add
# themselves to any of them.
RSpec.describe "Groups from the profile editor", type: :request do
  let(:password) { "Password123!" }
  let(:user) { create(:user, password: password) }
  let!(:person) { create(:person, name: "Dana Morris", user: user, email: user.email_address) }
  let!(:group) { create(:group, name: "The Midnight Troupe") }

  before { post handle_signin_path, params: { email_address: user.email_address, password: password } }

  it "has no way to join a group by its id" do
    expect { post "/profile/join_group", params: { group_id: group.id }, as: :json }
      .not_to change(GroupMembership, :count)

    expect(response).to have_http_status(:not_found)
    expect(person.reload.groups).to be_empty
  end

  it "has no search of every group" do
    get "/profile/search_groups", params: { q: "Midnight" }, headers: { "Accept" => "application/json" }

    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include("The Midnight Troupe")
  end

  it "still lists the groups a person is in, with the switch for each" do
    create(:group_membership, group: group, person: person)

    get profile_section_path("groups")

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("The Midnight Troupe", "profile-groups#toggleVisibility")
    expect(response.body).not_to include("profile-groups#openSearchModal", "profile-groups#joinGroup")
  end
end
