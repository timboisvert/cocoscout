# frozen_string_literal: true

require "rails_helper"

# A list's page → Upload a spreadsheet (newsletters plan, step 8): the file,
# its columns, the check, and the adding, with the paste flow's rules.
RSpec.describe "Uploading a spreadsheet of followers", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:owner_person) { create(:person, user: owner, name: "Tim Owner").tap { |p| owner.update!(default_person: p) } }
  let!(:org) { create(:organization, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:main) { MailingList.main_for!(org) }
  let(:csv) do
    "Name,Email\nRosa Delgado,rosa@example.com\nTom Kwan,tkwan@example.com\nGone Away,gone@example.com\nBad Address,bounced@example.com\nHere Already,here@example.com\nNo Email,nothing\n"
  end

  def doc = Nokogiri::HTML(response.body)

  def file(text = csv, name = "people.csv")
    Rack::Test::UploadedFile.new(StringIO.new(text), "text/csv", original_filename: name)
  end

  def kept
    post manage_mailing_list_upload_path(main), params: { spreadsheet: file }
    Rack::Utils.parse_query(URI.parse(response.location).query)["file"]
  end

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    post set_organization_path(id: org.id)
    Follower.for!(org, "gone@example.com").update!(status: "unsubscribed")
    EmailSuppression.create!(email: "bounced@example.com", reason: "bounced")
    main.mailing_list_memberships.create!(follower: Follower.for!(org, "here@example.com"))
  end

  it "starts with the file, and says an Excel file needs saving as CSV" do
    get manage_mailing_list_upload_path(main)
    expect(response).to have_http_status(:ok)
    expect(doc.at_css("[data-upload-step='1']").text.squish).to include("Choose the file", "An Excel file needs saving as CSV first")
    expect(doc.at_css("input[type='file'][name='spreadsheet']")).to be_present
    # The steps are the shared header, on the first one.
    steps = doc.at_css("[data-wizard-steps] nav")
    expect(steps.css("li").map { |step| step.text.squish }).to eq([ "1 Choose the file", "2 Match the columns", "3 Check and add" ])
    expect(steps.at_css("[aria-current=step]").text).to eq("Choose the file")
    expect(steps.css("a")).to be_empty

    post manage_mailing_list_upload_path(main), params: { spreadsheet: file("PK\u0003\u0004".b, "people.xlsx") }
    expect(response).to redirect_to(manage_mailing_list_upload_path(main))
    expect(flash[:alert]).to include("That is an Excel file")
  end

  it "keeps the file, shows its first rows, and guesses the columns" do
    expect { post manage_mailing_list_upload_path(main), params: { spreadsheet: file } }.to change(ActiveStorage::Blob, :count).by(1)
    follow_redirect!
    page = doc.at_css("[data-upload-step='2']")
    expect(page.text.squish).to include("6 rows in the file")
    expect(page.at_css("select[name='email'] option[selected]").text).to eq("Email")
    expect(page.at_css("select[name='name'] option[selected]").text).to eq("Name")
    expect(page.css("[data-upload-sample] tbody tr").size).to eq(5)
    expect(page.at_css("[data-upload-sample]").text).to include("Rosa Delgado", "rosa@example.com")
    expect(org.followers.count).to eq(2)
  end

  it "checks what the file would add, requires the tick, and adds the new people as uploaded by hand" do
    signed = kept
    get manage_mailing_list_upload_path(main, file: signed, check: 1, email: 1, name: 0)
    page = doc.at_css("[data-upload-step='3']")
    expect(page.at_css("[data-upload-addable]")["data-upload-addable"]).to eq("2")
    # The two steps already done lead back: to another file, and to the columns as chosen.
    expect(page.css("[data-wizard-steps] nav a").map { |a| [ a.text.squish, a["href"] ] })
      .to eq([ [ "Choose the file", manage_mailing_list_upload_path(main) ],
               [ "Match the columns", manage_mailing_list_upload_path(main, file: signed, email: 1, name: 0) ] ])
    expect(page.at_css("[data-wizard-steps] [aria-current=step]").text).to eq("Check and add")
    expect(page.text.squish).to include("2 people would be added", "Unsubscribed: won't be added", "Bounced before: won't be added", "Already on it", "Not an email address")
    expect(page.at_css("input[type='checkbox'][name='permission']")["class"]).to include("accent-pink-500")

    post manage_mailing_list_upload_add_path(main), params: { file: signed, email: 1, name: 0 }
    expect(flash[:alert]).to eq("Confirm these people signed up to hear from you before adding them.")
    expect(main.followers.count).to eq(1)

    perform_enqueued_jobs do
      post manage_mailing_list_upload_add_path(main), params: { file: signed, email: 1, name: 0, permission: "1" }
    end
    expect(response).to redirect_to(manage_mailing_list_path(main))
    expect(flash[:notice]).to eq("Added 2 people to #{main.name}.")
    rosa = org.followers.find_by!(email: "rosa@example.com")
    expect(rosa.name).to eq("Rosa Delgado")
    expect(rosa.mailing_lists).to include(main)
    source = rosa.follower_sources.sole
    expect(source).to have_attributes(kind: "upload", mailing_list_id: main.id, added_by_person_id: owner_person.id)
    expect(source.label(viewer: owner_person)).to start_with("From a spreadsheet you uploaded")
    # Hand-added, never someone who chose: no welcome email, and it counts for the first look.
    expect(NewsletterGuards::CHOSE_KINDS).not_to include("upload")
    expect(org.followers.find_by(email: "gone@example.com").mailing_lists).to be_empty
    expect(org.followers.find_by(email: "bounced@example.com")).to be_nil
    # The kept file is gone.
    expect(FollowerUpload.blob_for(signed, main)).to be_nil
  end

  it "adds a large file in the background and notifies whoever uploaded it" do
    stub_const("FollowerUpload::BACKGROUND_OVER", 1)
    signed = kept
    expect { post manage_mailing_list_upload_add_path(main), params: { file: signed, email: 1, name: 0, permission: "1" } }
      .to have_enqueued_job(FollowerUploadJob)
    expect(flash[:notice]).to eq("Adding 2 people to #{main.name}. You are notified when it is done.")
    expect(main.followers.count).to eq(1)

    perform_enqueued_jobs
    expect(main.followers.count).to eq(3)
    notice = owner.notifications.order(:id).last
    expect(notice.title).to eq("Your spreadsheet added 2 people to #{main.name}.")
    expect(notice.path).to eq(manage_mailing_list_path(main))
    expect(FollowerUpload.blob_for(signed, main)).to be_nil
  end

  it "won't use a file kept for another list, or one that is gone" do
    other = org.mailing_lists.create!(name: "Kids shows", kind: "group")
    signed = kept
    get manage_mailing_list_upload_path(other, file: signed)
    expect(response).to redirect_to(manage_mailing_list_upload_path(other))
    post manage_mailing_list_upload_add_path(other), params: { file: "nonsense", email: 1, permission: "1" }
    expect(flash[:alert]).to eq("That file is no longer here. Upload it again.")
  end

  it "goes back to the columns when no email column is chosen" do
    signed = kept
    get manage_mailing_list_upload_path(main, file: signed, check: 1, email: "", name: 0)
    expect(doc.at_css("[data-upload-step='2']")).to be_present
    expect(response.body).to include("Choose the column that holds the email addresses.")
  end
end
