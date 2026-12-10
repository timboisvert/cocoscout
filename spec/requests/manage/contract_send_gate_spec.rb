# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Contract wizard send gate (require a CocoScout user)", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:contract) { create(:contract, organization: org, contractor_name: "Sound Co", contractor_email: "sound@example.com") }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  it "resolves signer_person_record from a linked person or matching email" do
    expect(contract.signer_person_record).to be_nil
    person = create(:person, name: "Dan", email: "sound@example.com")
    org.people << person
    expect(contract.reload.signer_person_record).to eq(person) # email match
  end

  it "blocks sending when no CocoScout user is attached" do
    post manage_send_contract_wizard_path(contract)

    expect(response).to redirect_to(manage_send_contract_wizard_path(contract))
    expect(flash[:alert]).to match(/Attach a CocoScout user/)
    expect(contract.reload.signing_state).not_to eq("out_for_signature")
  end

  it "link_signer attaches an existing person and creates the contractor" do
    person = create(:person, name: "Dan", email: "dan@example.com")

    post manage_link_signer_contract_wizard_path(contract), params: { person_id: person.id }

    contract.reload
    expect(contract.contractor).to be_present
    expect(contract.contractor.person).to eq(person)
    expect(contract.signer_person_record).to eq(person)
  end

  it "link_signer reuses an existing contractor whose name differs only by whitespace/case" do
    existing = create(:contractor, organization: org, name: "Sound Co")
    # A legacy un-normalized row (predates the name squish) — write raw SQL so
    # normalization doesn't clean it up.
    Contractor.where(id: existing.id).update_all("name = 'sound co '")
    person = create(:person, name: "Dan", email: "dan@example.com")

    expect {
      post manage_link_signer_contract_wizard_path(contract), params: { person_id: person.id }
    }.not_to change(Contractor, :count)

    expect(contract.reload.contractor).to eq(existing)
    expect(existing.reload.person).to eq(person)
  end

  # Tim, 2026-12-10: a contractor made from the New Contract pop-up with
  # "Invite by email" was never invited. Creating the person sends nothing;
  # the invitation goes out with the contract.
  describe "sending to a signer with no account" do
    include ActiveJob::TestHelper

    let!(:signer) { create(:person, name: "Abby Signer", email: "sound@example.com", user: nil) }

    before do
      org.people << signer
      contract.update!(signing_mode: :esign, signing_state: :awaiting_send)
    end

    it "says on the Send step that the invitation is sent with the contract" do
      get manage_send_contract_wizard_path(contract)

      expect(response.body).to include("Abby Signer has no CocoScout account yet, so an invitation to CocoScout is sent with the contract.")
      expect(response.body).not_to include("invited, hasn't joined yet")
    end

    it "invites the signer to CocoScout when the contract is sent" do
      expect {
        post manage_send_contract_wizard_path(contract)
      }.to change(PersonInvitation.where(email: "sound@example.com", organization: org), :count).by(1)
        .and have_enqueued_mail(Manage::PersonMailer, :person_invitation)

      expect(contract.reload.signing_state).to eq("out_for_signature")
      expect(signer.reload.user).to be_present
      expect(flash[:notice]).to eq("Contract sent to Sound Co for signature, with an invitation to CocoScout.")
    end

    it "sends no invitation to a signer who already has an account" do
      signer.update!(user: create(:user, email_address: "sound@example.com"))

      expect {
        post manage_send_contract_wizard_path(contract)
      }.not_to change(PersonInvitation, :count)

      expect(contract.reload.signing_state).to eq("out_for_signature")
      expect(flash[:notice]).to eq("Contract sent to Sound Co for signature.")
    end
  end
end
