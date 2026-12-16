# frozen_string_literal: true

require "rails_helper"

# The profile opens on the performer: their picture, their name, and the
# list of what is left. It has no welcome box (Tim, 2026-12-14: "Get rid of
# the big welcome to my profile box. That's not the right way to do it"),
# and the full-page welcome before that (with its redirect) is long gone.
RSpec.describe "The profile's first visit", type: :request do
  let(:password) { "Password123!" }
  let(:user) { create(:user, password: password) }

  before do
    Person.create!(email: user.email_address, name: "Performer", user: user)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  it "opens on the performer and what is left, with no welcome box and no redirect" do
    get profile_path

    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-intro-guide]")).to be_nil
    expect(response.body).not_to include("Welcome to your")
    expect(page.at_css("#basic-info input[name='person[name]']")["value"]).to eq("Performer")
    expect(page.at_css("#profile-checklist h2").text).to eq("0 of 7 done")
  end

  it "has no welcome guide left to dismiss" do
    post guide_dismiss_path("profile_intro")

    expect(response).to have_http_status(:unprocessable_content)
  end
end
