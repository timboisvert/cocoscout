# frozen_string_literal: true

require "rails_helper"

# Organization settings → Nonprofit (1.6): the one place an organization
# says it is a nonprofit, with the facts kept beside the answer.
RSpec.describe "Organization settings, Nonprofit", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner, name: "Riverside Players") }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:path) { section_manage_organization_path(org, section: "nonprofit") }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def doc = Nokogiri::HTML(response.body)

  def say_yes(**more)
    patch nonprofit_manage_organization_path(org), params: { nonprofit: {
      answer: "yes", kind: "c3", legal_name: "Riverside Players, Inc.", ein: "36-4471902", year_start_month: "7", state: "FL",
      signer_name: "Lucille Tran", signer_title: "Board president" }.merge(more) }
  end

  it "sits below Locations in the side list" do
    get path
    expect(response).to have_http_status(:ok)
    labels = doc.at_css("nav[data-section-list]").css("a").map { |a| a.text.squish }
    expect(labels.first(5)).to eq([ "Basic Information", "People", "Locations", "Nonprofit", "Visual Assets" ])
  end

  it "starts as No, with what Yes changes beside it and no links" do
    get path
    expect(doc.at_css("#nonprofit-answer-no")["checked"]).to be_present
    expect(doc.at_css("#nonprofit-answer-yes")["checked"]).to be_nil
    hub = doc.at_css("[data-nonprofit-hub]")
    expect(hub.at_css("h2").text).to eq("What Yes changes")
    expect(hub.css("a")).to be_empty
    expect(hub.text).to include("The price of CocoScout is the same either way.")
  end

  it "saves the answer and everything kept with it" do
    say_yes
    expect(response).to redirect_to(path)
    expect(flash[:notice]).to eq("Saved. Riverside Players, Inc. is a 501(c)(3).")
    status = org.reload.nonprofit_status
    expect(status).to have_attributes(nonprofit?: true, kind: "c3", ein_words: "36-4471902", year_start_month: 7, state: "FL", signer_words: "Lucille Tran, Board president")

    get path
    expect(doc.at_css("#nonprofit-answer-yes")["checked"]).to be_present
    expect(doc.at_css("#nonprofit_kind_c3")["checked"]).to be_present
    expect(doc.at_css("#nonprofit_ein")["value"]).to eq("36-4471902")
    expect(doc.at_css("#nonprofit_year_start_month option[selected]").text).to eq("July")
    hub = doc.at_css("[data-nonprofit-hub]")
    expect(hub.at_css("h2").text).to eq("What this changes")
    expect(hub.css("li").first.css("span > span").map { |span| span.text.squish }).to eq([ "Donation receipts", "Say tax-deductible, with the EIN" ])
    expect(hub.css("li a").map { |a| a["href"] }).to include(manage_ticketing_settings_section_path(section: "donations"))
  end

  it "saves nothing when the EIN isn't one" do
    say_yes(ein: "12-34")
    expect(flash[:alert]).to eq("An EIN has 9 digits, like 12-3456789. Nothing was saved.")
    expect(org.reload.nonprofit).to be(false)
    expect(org.tax_setting).to be_nil
  end

  it "keeps a certificate, and takes it off file" do
    say_yes
    patch nonprofit_certificate_manage_organization_path(org), params: { certificate: { state: "FL", number: "85-8012345678C-9", expires_on: "2029-03-31" } }
    expect(flash[:notice]).to eq("The certificate is saved.")
    get path
    expect(doc.at_css("[data-nonprofit-paper='certificate']").text.squish).to include("Florida, number 85-8012345678C-9, good until March 31, 2029")

    delete nonprofit_paper_manage_organization_path(org, paper: "certificate")
    expect(org.reload.nonprofit_status.certificate).to be_nil
  end

  it "going back to No keeps what was entered" do
    say_yes
    patch nonprofit_manage_organization_path(org), params: { nonprofit: { answer: "no" } }
    expect(flash[:notice]).to eq("Saved. Riverside Players is not a nonprofit.")
    expect(org.reload.nonprofit).to be(false)
    expect(org.nonprofit_profile.kind).to eq("c3")
  end

  it "is the owner's and managers' only" do
    other = create(:user, password: password)
    create(:organization_role, user: other, organization: org, company_role: "member") rescue nil
    delete signout_path rescue nil
    post handle_signin_path, params: { email_address: other.email_address, password: password }
    patch nonprofit_manage_organization_path(org), params: { nonprofit: { answer: "yes" } }
    expect(org.reload.nonprofit).to be(false)
  end
end
