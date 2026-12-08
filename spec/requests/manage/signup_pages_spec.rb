# frozen_string_literal: true

require "rails_helper"

# Newsletters → Sign-up page (newsletters plan, step 8): the address, a QR
# code to print, the link for a profile, and a form for the organization's
# own website.
RSpec.describe "The sign-up page, for the organization", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:owner_person) { create(:person, user: owner, name: "Tim Owner").tap { |p| owner.update!(default_person: p) } }
  let!(:org) { create(:organization, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:main) { MailingList.main_for!(org) }
  let!(:kids) { org.mailing_lists.create!(name: "Kids shows", kind: "group") }

  def doc = Nokogiri::HTML(response.body)

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    post set_organization_path(id: org.id)
  end

  it "shows the main list's address, a QR code, the profile link, and a form that posts to the page" do
    get manage_signup_page_path
    expect(response).to have_http_status(:ok)
    url = mailing_list_signup_url(code: main.reload.short_code)
    expect(url).to match(%r{/m/[A-Z0-9]{5}\z})
    expect(doc.at_css("[data-signup-address] input")["value"]).to eq(url)
    expect(doc.at_css("[data-signup-qr] svg")).to be_present
    expect(doc.at_css("[data-signup-profile] input")["value"]).to eq(url)
    snippet = doc.at_css("[data-signup-form] textarea").text
    expect(snippet).to include(%(<form action="#{url}" method="post">), %(name="email"), %(name="name"), %(name="website"))
    expect(doc.at_css("[data-signup-qr] a")["href"]).to eq(manage_signup_page_print_path)
    # Each list has its own page.
    expect(doc.css("[data-signup-lists] a").map { |a| a.text.strip }).to eq([ "#{main.name} (your main list)", "Kids shows" ])
  end

  it "shows another list's own address" do
    get manage_signup_page_path(list_id: kids.id)
    expect(doc.at_css("[data-signup-address] input")["value"]).to eq(mailing_list_signup_url(code: kids.reload.short_code))
    expect(doc.at_css("[data-signup-address]").text.squish).to include("get news from Kids shows")
  end

  it "prints the QR code on a sheet of its own" do
    get manage_signup_page_print_path(list_id: kids.id)
    expect(response).to have_http_status(:ok)
    sheet = doc.at_css("[data-signup-print]")
    expect(sheet.text.squish).to include("Get news from Kids shows", "Scan the code")
    expect(sheet.at_css("svg")).to be_present
    expect(sheet.text.squish).to include("Or go to www.example.com/m/#{kids.reload.short_code}")
  end

  it "falls back to the main list for a list that isn't this organization's" do
    other = create(:organization).mailing_lists.create!(name: "Theirs", kind: "group")
    get manage_signup_page_path(list_id: other.id)
    expect(doc.at_css("[data-signup-address] input")["value"]).to eq(mailing_list_signup_url(code: main.reload.short_code))
  end

  it "is linked from Followers and from a list's page, where the new sources can be filtered" do
    get manage_newsletter_followers_path
    expect(doc.at_css("[data-follower-actions]").css("a").map { |a| a["href"] })
      .to eq([ manage_mailing_list_upload_path(main), manage_signup_page_path, manage_welcome_email_path, manage_follower_growth_path ])
    get manage_mailing_list_path(kids)
    expect(response.body).to include(manage_signup_page_path(list_id: kids.id), manage_mailing_list_upload_path(kids), "Sign-up page", "From a spreadsheet")
  end
end
