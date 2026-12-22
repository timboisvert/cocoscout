# frozen_string_literal: true

require "rails_helper"

# The duplicate person finder in superadmin: the groups, and keeping one
# person of a group.
RSpec.describe "Superadmin duplicate people", type: :request do
  let(:superadmin) { create(:user, email_address: User::SUPERADMIN_EMAILS.first) }

  def sign_in(user)
    post handle_signin_path, params: { email_address: user.email_address, password: "Password123!" }
  end

  it "shows each group with why, and a way to keep each person" do
    first = create(:person, name: "Dana Morris", email: "dana@example.com")
    second = create(:person, name: "D. Morris", email: "dana@example.com")
    sign_in(superadmin)

    get duplicate_people_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Same email address", "Dana Morris", "D. Morris")
    expect(response.body).to include("merge-duplicates-0-#{first.id}", "merge-duplicates-0-#{second.id}")
  end

  it "says so when there are none" do
    sign_in(superadmin)

    get duplicate_people_path

    expect(response.body).to include("No duplicates found")
  end

  it "keeps one person and merges the others into them" do
    keep = create(:person, name: "Dana Morris", email: "dana@example.com")
    other = create(:person, name: "D. Morris", email: "dana@example.com")
    show = create(:show)
    availability = create(:show_availability, :available, available_entity: other, show: show)
    sign_in(superadmin)

    post merge_duplicate_people_path, params: { keep_id: keep.id, merge_ids: other.id.to_s }

    expect(response).to redirect_to(duplicate_people_path)
    expect(Person.exists?(other.id)).to be(false)
    expect(availability.reload.available_entity).to eq(keep)
  end

  it "is not for anyone else" do
    sign_in(create(:user))

    get duplicate_people_path

    expect(response).not_to have_http_status(:ok)
  end
end
