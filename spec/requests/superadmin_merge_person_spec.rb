# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Superadmin merging one person into another", type: :request do
  let(:password) { "Password123!" }
  let(:superadmin) { create(:user, email_address: User::SUPERADMIN_EMAILS.first, password: password) }
  let(:source) { create(:person, name: "Dana Morris") }
  let(:target) { create(:person, name: "Dana M. Morris") }

  before { post handle_signin_path, params: { email_address: superadmin.email_address, password: password } }

  it "merges, moving the account, where it used to raise" do
    account = create(:user)
    source.update!(user: account)

    post merge_person_path(source), params: { target_person_id: target.id }

    expect(response).to redirect_to(person_detail_path(target))
    expect(flash[:notice]).to eq("Successfully merged Dana Morris into Dana M. Morris")
    expect(target.reload.user).to eq(account)
    expect(Person.exists?(source.id)).to be(false)
  end

  it "says what was in the way, and deletes nothing, for a person with a tax form" do
    form = create(:w9_submission, person: source)

    post merge_person_path(source), params: { target_person_id: target.id }

    expect(response).to redirect_to(person_detail_path(source))
    expect(flash[:alert]).to start_with("Not merged. Dana Morris has records a merge can't move")
    expect(flash[:alert]).to include("1 w9 submission")
    expect(W9Submission.exists?(form.id)).to be(true)
    expect(Person.exists?(source.id)).to be(true)
  end

  it "says so on the merge form" do
    get person_detail_path(source)

    expect(response.body).to include("anything else a merge can't move is not merged")
  end
end
