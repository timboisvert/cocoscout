# frozen_string_literal: true

require "rails_helper"

# Newsletters → Welcome email (newsletters plan, step 8): the switch, and
# the email written in the composer, with no audience and no Send.
RSpec.describe "The welcome email", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:owner_person) { create(:person, user: owner, name: "Tim Owner").tap { |p| owner.update!(default_person: p) } }
  let!(:org) do
    create(:organization, :pro, name: "Stars & Garters", owner: owner, newsletter_reply_to: "box@starsandgarters.example",
                                email_mailing_address: "1 Main St, Chicago, IL 60601")
  end
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:welcome) { FollowerWelcome.existing(org) }

  def doc = Nokogiri::HTML(response.body)

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    post set_organization_path(id: org.id)
    ActionMailer::Base.deliveries.clear
  end

  it "opens the composer with the switch off, no audience, and no Send" do
    get manage_welcome_email_path
    expect(response).to have_http_status(:ok)
    expect(welcome).to have_attributes(kind: "welcome", status: "draft", subject: "Welcome to Stars & Garters")
    section = doc.at_css("[data-welcome-switch]")
    expect(section["data-welcome-switch"]).to eq("off")
    expect(section.text.squish).to include("Send it to each new follower", "It is off, so no new follower is sent it.",
                                           "People you add by hand, paste, upload, or bring in from Contacts", "It never purchases more by itself")
    form = doc.at_css("form#follower-email-form")
    expect(form["action"]).to eq(manage_welcome_email_path)
    expect(doc.at_css("[data-controller~='email-composer']")["data-email-composer-preview-url-value"]).to eq(manage_welcome_email_preview_path)
    expect(response.body).not_to include("Review and send")
    # Over the preview: a computer and a phone button (icons, the computer pressed), and a Dark mode switch that starts off.
    controls = doc.at_css("[data-preview-controls]")
    screens = controls.css("button[data-email-composer-target='device']")
    expect(screens.map { |button| [ button["data-device"], button["aria-label"], button["title"], button["aria-pressed"] ] })
      .to eq([ %w[computer Computer Computer true], %w[phone Phone Phone false] ])
    expect(screens.map { |button| button.text.strip }).to all(eq(""))
    expect(screens.map { |button| button.at_css("svg[aria-hidden='true']") }).to all(be_present)
    switch = controls.at_css("[data-preview-dark] input[type='checkbox'][data-email-composer-target='dark']")
    expect(switch["aria-label"]).to eq("Dark mode")
    expect(switch["data-action"]).to eq("change->email-composer#dark")
    expect(switch["checked"]).to be_nil
    expect(controls.at_css("[data-preview-dark] label[for='#{switch['id']}']").text).to eq("Dark mode")
    # No menu of followers' names to draw the preview as.
    expect(doc.at_css("[data-preview-bar] select")).to be_nil
    expect(doc.at_css("[data-preview-reader], [data-email-composer-target='reader']")).to be_nil
    expect(response.body).not_to include("Preview as", "As you", "Read as")
    expect(doc.text).to include("Dark mode is a close guess")
    # Opening it again makes no second one.
    get manage_welcome_email_path
    expect(org.follower_emails.where(kind: "welcome").count).to eq(1)
  end

  it "saves as it is typed, and by the Save button" do
    get manage_welcome_email_path
    patch manage_welcome_email_path, as: :json,
          params: { follower_email: { subject: "Hello, {{first_name|friend}}" }, block_order: [ "a1" ],
                    blocks: { "a1" => { "type" => "text", "html" => "<div>Glad you are here.</div><script>x</script>" } } }
    expect(response.parsed_body).to eq("saved" => true)
    expect(welcome.reload.subject).to eq("Hello, {{first_name|friend}}")
    expect(welcome.blocks.sole).to include("type" => "text", "html" => "<div>Glad you are here.</div>")

    patch manage_welcome_email_path, params: { follower_email: { subject: "Welcome" } }
    expect(response).to redirect_to(manage_welcome_email_path)
    expect(flash[:notice]).to eq("Welcome email saved.")
  end

  it "turns on and off, and says what is still in the way" do
    get manage_welcome_email_path
    patch manage_welcome_email_switch_path, params: { on: "1" }
    expect(org.reload.welcome_email_on).to be(true)
    follow_redirect!
    expect(doc.at_css("[data-welcome-switch]")["data-welcome-state"]).to eq("unwritten")
    expect(doc.at_css("[data-welcome-switch]").text).to include("nothing is sent until the email below has a subject and something in it")

    welcome.update!(blocks: [ { "id" => "a1", "type" => "text", "html" => "<div>Hi.</div>" } ])
    get manage_welcome_email_path
    expect(doc.at_css("[data-welcome-switch]")["data-welcome-state"]).to eq("sending")
    expect(doc.at_css("[data-welcome-switch]").text).to include("Each new follower is sent it once")

    org.update!(email_mailing_address: nil)
    get manage_welcome_email_path
    expect(doc.at_css("[data-welcome-switch]").text).to include("until you have set where replies go and your mailing address")

    patch manage_welcome_email_switch_path, params: { on: "0" }
    expect(org.reload.welcome_email_on).to be(false)
  end

  it "draws the preview, sends a test, and keeps a picture" do
    get manage_welcome_email_path
    welcome.update!(blocks: [ { "id" => "a1", "type" => "text", "html" => "<div>Glad you are here, {{first_name|friend}}.</div>" } ])
    get manage_welcome_email_preview_path
    expect(response.body).to include("Glad you are here, Tim.")
    expect(response.body).not_to include("#1c1c1e")
    get manage_welcome_email_preview_path(dark: 1)
    expect(response.body).to include("Glad you are here, Tim.", "#1c1c1e")

    perform_enqueued_jobs { post manage_welcome_email_test_path, params: { addresses: "me@example.com" } }
    expect(response).to redirect_to(manage_welcome_email_path)
    mail = ActionMailer::Base.deliveries.sole
    expect(mail.to).to eq([ "me@example.com" ])
    expect(mail.subject).to start_with("[Test] ")
    expect(welcome.follower_email_deliveries).to be_empty

    post manage_welcome_email_images_path, params: { image: fixture_file_upload("test_image.png", "image/png") }
    expect(response.parsed_body["id"]).to eq(welcome.images.blobs.sole.id)
  end

  it "says how many it has gone to" do
    org.update!(welcome_email_on: true)
    get manage_welcome_email_path
    welcome.update!(blocks: [ { "id" => "a1", "type" => "text", "html" => "<div>Hi.</div>" } ])
    follower = Follower.for!(org, "jordan@example.com")
    MailingList.main_for!(org).mailing_list_memberships.create!(follower: follower)
    FollowerWelcome.deliver(follower)
    get manage_welcome_email_path
    expect(doc.at_css("[data-welcome-sent]").text.squish).to eq("Sent to 1 new follower so far.")
  end

  it "is never among the drafts or sent emails, and can't be opened or sent as a newsletter" do
    get manage_welcome_email_path
    welcome.update!(sent_at: Time.current, recipient_count: 3)
    get manage_mailing_lists_path
    expect(response.body).not_to include("Welcome to Stars &amp; Garters")
    expect(doc.at_css("[data-latest-email], [data-recent-emails]")).to be_nil
    get manage_follower_emails_path
    expect(response.body).not_to include("Welcome to Stars &amp; Garters")
    get manage_newsletter_followers_path
    expect(doc.at_css("[data-follower-actions] a[href='#{manage_welcome_email_path}']").text.squish).to eq("Welcome email Switched off")
    get manage_edit_follower_email_path(welcome)
    expect(response).to have_http_status(:not_found)
    post manage_follower_email_deliver_path(welcome)
    expect(response).to have_http_status(:not_found)
  end
end
