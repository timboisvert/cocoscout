# frozen_string_literal: true

require "rails_helper"

# Every page of Newsletters is the organization's owners' and managers'
# (Manage::PaidFeatureGate): the pages added with the newsletter tool too.
RSpec.describe "Newsletters, for owners and managers only", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner, name: "Stars & Garters") }
  let(:member) { create(:user, password: password) }
  let!(:list) { MailingList.main_for!(org) }
  let!(:follower) { Follower.for!(org, "rosa@example.com", name: "Rosa Delgado", consented: true) }

  before do
    create(:organization_role, user: member, organization: org, company_role: "member")
    post handle_signin_path, params: { email_address: member.email_address, password: password }
    post set_organization_path(id: org.id)
  end

  it "keeps a production-team member out of the tool's new pages" do
    [
      manage_follower_path(follower), manage_follower_growth_path, manage_signup_page_path, manage_welcome_email_path,
      manage_mailing_list_upload_path(list), manage_follower_email_start_path, manage_follower_emails_compare_path
    ].each do |path|
      get path
      expect(response).not_to have_http_status(:ok), "#{path} opened for someone who isn't a manager"
      expect(response.body).not_to include("rosa@example.com")
    end
    expect { patch manage_welcome_email_switch_path, params: { on: "1" } }.not_to(change { org.reload.welcome_email_on })
  end

  it "removes a spreadsheet that was uploaded and never finished, a day later" do
    signed = FollowerUpload.keep!(Rack::Test::UploadedFile.new(StringIO.new("Name,Email\nRosa,rosa@example.com\n"), "text/csv", original_filename: "people.csv"), list)
    blob = FollowerUpload.blob_for(signed, list)
    other = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("x"), filename: "poster.txt", content_type: "text/plain", identify: false)
    FollowerUploadCleanupJob.perform_now
    expect(ActiveStorage::Blob.exists?(blob.id)).to be(true)

    blob.update_column(:created_at, 2.days.ago)
    other.update_column(:created_at, 2.days.ago)
    FollowerUploadCleanupJob.perform_now
    expect(ActiveStorage::Blob.exists?(blob.id)).to be(false)
    expect(ActiveStorage::Blob.exists?(other.id)).to be(true)
  end
end
