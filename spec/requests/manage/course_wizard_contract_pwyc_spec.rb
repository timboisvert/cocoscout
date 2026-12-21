# frozen_string_literal: true

require "rails_helper"

# Tim, 2026-12-21: a run scheduled on a contract priced Pay what you can
# "doesn't acknowledge that it was created on a contract ... I need to be
# able to make the course pay what you can according to the contract."
RSpec.describe "Course wizard: a run on a contract priced Pay what you can", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:contract) do
    create(:contract, :active, organization: org, contractor_name: "Thea Example").tap do |one|
      one.update!(draft_data: (one.draft_data || {}).merge("ticketing" => { "pricing" => "pay_what_you_can", "minimum" => "5.00" }))
    end
  end

  around do |example|
    original = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    example.run
    Rails.cache = original
  end

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def cache_key = "course_offering_wizard:#{owner.id}:#{org.id}"

  def start(**more)
    Rails.cache.write(cache_key, { title: "Clown Lab", currency: "usd", schedule_mode: "contract", contract_id: contract.id }.merge(more), expires_in: 1.hour)
  end

  it "starts the run as Pay what you can with the contract's minimum, though Courses settings don't allow it, and saves it" do
    expect(org.course_pwyc_enabled?).to be(false)
    start
    get manage_course_wizard_pricing_path
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-pwyc-contract]").text.squish).to include("Your contract with Thea Example is priced Pay what you can", "the contract's minimum")
    expect(page.at_css("#wizard_pricing_pay_what_you_can")["checked"]).to be_present
    expect(page.at_css("#wizard_minimum")&.[]("value").to_s).to include("5")

    post manage_course_wizard_pricing_path, params: { pricing: "pay_what_you_can", minimum_on: "1", minimum: "5" }
    expect(response).to redirect_to(manage_course_wizard_details_path)
    expect(Rails.cache.read(cache_key).with_indifferent_access).to include(pricing: "pay_what_you_can", price_cents: 500)
  end

  it "says nothing of it for a contract at a fixed price" do
    contract.update!(draft_data: contract.draft_data.merge("ticketing" => { "pricing" => "fixed" }))
    start
    get manage_course_wizard_pricing_path
    expect(response.body).not_to include("data-pwyc-contract", "wizard_pricing_pay_what_you_can")
  end
end
