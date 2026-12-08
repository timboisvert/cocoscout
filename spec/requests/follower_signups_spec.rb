# frozen_string_literal: true

require "rails_helper"

# A list's public sign-up page (newsletters plan, step 8): the address goes
# in, one email goes out, and nobody is on the list until its link is clicked.
RSpec.describe "A list's sign-up page", type: :request do
  include ActiveJob::TestHelper

  let(:owner) { create(:user) }
  let!(:org) { create(:organization, name: "The Holly Problem", owner: owner) }
  let(:main) { MailingList.main_for!(org) }
  let(:kids) { org.mailing_lists.create!(name: "Kids shows", kind: "group") }

  def doc = Nokogiri::HTML(response.body)

  def confirm_link
    mail = ActionMailer::Base.deliveries.last
    (mail.html_part ? mail.html_part.body.to_s : mail.body.to_s)[%r{/follow/confirm/[^"]+}]
  end

  before { ActionMailer::Base.deliveries.clear }

  it "shows the organization, an optional first name, and the email field, with no sign-in" do
    get mailing_list_signup_path(code: main.short_code!)
    expect(response).to have_http_status(:ok)
    page = doc.at_css("[data-follower-signup='form']")
    expect(page.text.squish).to include("Get news from The Holly Problem", "First name (optional)", "Email address")
    expect(page.at_css("form")["action"]).to eq(mailing_list_signup_path(code: main.short_code))
    expect(page.at_css("input[name='website']")).to be_present
    expect(page.at_css("input[name='email'][required]")).to be_present
  end

  it "names the list on a page that isn't the main list's" do
    get mailing_list_signup_path(code: kids.short_code!)
    expect(doc.at_css("[data-follower-signup]").text.squish).to include("Get news from Kids shows", "The Holly Problem sends it.")
  end

  it "is at /m/ and the list's five-character key from ShortKeyService, in either case" do
    code = kids.short_code!
    expect(code).to match(/\A[A-Z0-9]{5}\z/)
    expect(mailing_list_signup_path(code: code)).to eq("/m/#{code}")
    expect(ShortKeyService.find_by_key(type: :mailing_list, key: code.downcase)).to eq(kids)
    # Made once, and kept.
    expect(kids.short_code!).to eq(code)
    expect(MailingList.find(kids.id).short_code!).to eq(code)
    expect(kids.reload.signup_key).to be_nil

    get "/m/#{code.downcase}"
    expect(response).to have_http_status(:ok)
    expect(doc.at_css("[data-follower-signup='form'] form")["action"]).to eq("/m/#{code}")
  end

  it "is the address an email's Follow button opens, and is on the superadmin's keys page" do
    url = FollowerSignup.url_for(kids, host: "cocoscout.com", protocol: "https")
    expect(url).to eq("https://cocoscout.com/m/#{kids.short_code}")

    superadmin = create(:user, email_address: User::SUPERADMIN_EMAILS.first)
    post handle_signin_path, params: { email_address: superadmin.email_address, password: "Password123!" }
    get keys_monitor_path(filter: "mailing_list")
    expect(response).to have_http_status(:ok)
    expect(doc.css("tbody code").map { |code| code.text.strip }).to eq([ "/m/#{kids.short_code}" ])
    expect(response.body).to include("Mailing lists (/m/)", "1 mailing list", "Kids shows")
    get keys_monitor_path
    expect(doc.css("tbody code").map { |code| code.text.strip }).to include("/m/#{kids.short_code}")
  end

  it "is not found for an unknown key or an archived list" do
    get mailing_list_signup_path(code: "NOPE1")
    expect(response).to have_http_status(:not_found)
    code = kids.short_code!
    kids.update!(archived_at: Time.current)
    get mailing_list_signup_path(code: code)
    expect(response).to have_http_status(:not_found)
  end

  # The addresses handed out before the short codes: /follow/<ten characters>.
  describe "an address from before the short codes" do
    before { kids.update_column(:signup_key, "oldkey1234") }

    it "goes on to the list's /m/ address for good" do
      get "/follow/oldkey1234"
      expect(response).to have_http_status(:moved_permanently)
      expect(response).to redirect_to(mailing_list_signup_path(code: kids.reload.short_code))
      follow_redirect!
      expect(doc.at_css("[data-follower-signup='form']").text.squish).to include("Get news from Kids shows")
    end

    it "still takes the post of a form on the organization's own website" do
      perform_enqueued_jobs { post "/follow/oldkey1234", params: { email: "site@example.com" } }
      expect(response).to redirect_to(mailing_list_signup_path(code: kids.reload.short_code, sent: 1))
      mail = ActionMailer::Base.deliveries.sole
      expect(mail.subject).to eq("Confirm that you want news from Kids shows")
      # The email's own links are the new address and the confirming link.
      body = mail.html_part ? mail.html_part.body.to_s : mail.body.to_s
      expect(body).not_to include("/follow/oldkey1234")
    end

    it "is not found for a key nobody has, a short code under the old address, or an archived list" do
      get "/follow/nope"
      expect(response).to have_http_status(:not_found)
      get "/follow/#{kids.short_code!}"
      expect(response).to have_http_status(:not_found)
      post "/follow/nope", params: { email: "site@example.com" }
      expect(response).to have_http_status(:not_found)
      kids.update!(archived_at: Time.current)
      get "/follow/oldkey1234"
      expect(response).to have_http_status(:not_found)
    end
  end

  it "sends one email, and adds the follower to that list only when its link is clicked" do
    perform_enqueued_jobs do
      post mailing_list_signup_path(code: kids.short_code!), params: { email: " Jordan@Example.com ", name: "Jordan" }
    end
    expect(response).to redirect_to(mailing_list_signup_path(code: kids.short_code, sent: 1))
    follow_redirect!
    expect(doc.at_css("[data-follower-signup='sent']").text.squish).to include("Check your email", "We sent a link to jordan@example.com.")
    expect(org.followers).to be_empty

    mail = ActionMailer::Base.deliveries.sole
    expect(mail.to).to eq([ "jordan@example.com" ])
    expect(mail.subject).to eq("Confirm that you want news from Kids shows")

    get confirm_link
    expect(response).to have_http_status(:ok)
    expect(doc.at_css("[data-follower-signup-confirmed='yes']")).to be_present
    follower = org.followers.sole
    expect(follower).to have_attributes(email: "jordan@example.com", name: "Jordan", status: "subscribed")
    expect(follower.consented_at).to be_present
    # That list, and nothing else: not the main list.
    expect(follower.mailing_lists.to_a).to eq([ kids ])
    source = follower.follower_sources.sole
    expect(source).to have_attributes(kind: "signup", mailing_list_id: kids.id)
    expect(source.label).to start_with("From your sign-up page")
    expect(FollowerEmailWhy.template(source).first).to eq("follower_email_footer_signup")
    expect(NewsletterGuards::CHOSE_KINDS).to include("signup")

    # The link again adds nothing.
    get confirm_link
    expect(org.followers.count).to eq(1)
    expect(follower.reload.follower_sources.count).to eq(1)
  end

  it "takes a post from another website, with no token" do
    ActionController::Base.allow_forgery_protection = true
    perform_enqueued_jobs { post mailing_list_signup_path(code: main.short_code!), params: { email: "site@example.com" } }
    expect(response).to redirect_to(mailing_list_signup_path(code: main.short_code, sent: 1))
    expect(ActionMailer::Base.deliveries.size).to eq(1)
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  it "answers the same way for someone already on the list, and writes to them that they are" do
    follower = Follower.for!(org, "here@example.com")
    main.mailing_list_memberships.create!(follower: follower)
    perform_enqueued_jobs { post mailing_list_signup_path(code: main.short_code!), params: { email: "here@example.com" } }
    expect(response).to redirect_to(mailing_list_signup_path(code: main.short_code, sent: 1))
    expect(ActionMailer::Base.deliveries.sole.subject).to eq("You already get news from The Holly Problem")
  end

  it "sends nothing for a filled-in trap field or a suppressed address, and says the same" do
    EmailSuppression.create!(email: "bounced@example.com", reason: "bounced")
    perform_enqueued_jobs do
      post mailing_list_signup_path(code: main.short_code!), params: { email: "bot@example.com", website: "http://spam.example" }
      expect(response).to redirect_to(mailing_list_signup_path(code: main.short_code, sent: 1))
      post mailing_list_signup_path(code: main.short_code), params: { email: "bounced@example.com" }
      expect(response).to redirect_to(mailing_list_signup_path(code: main.short_code, sent: 1))
    end
    expect(ActionMailer::Base.deliveries).to be_empty
    expect(org.followers).to be_empty
  end

  it "asks again for something that isn't an email address" do
    post mailing_list_signup_path(code: main.short_code!), params: { email: "not an email" }
    expect(response).to redirect_to(mailing_list_signup_path(code: main.short_code))
    expect(flash[:alert]).to eq("Enter an email address to sign up.")
  end

  it "lets someone who unsubscribed sign up again, and never puts back someone who bounced" do
    gone = Follower.for!(org, "back@example.com").tap { |f| f.update!(status: "unsubscribed") }
    FollowerSignup.confirm!(main, "back@example.com")
    expect(gone.reload.status).to eq("subscribed")
    expect(gone.mailing_lists).to include(main)

    bounced = Follower.for!(org, "bad@example.com").tap { |f| f.update!(status: "bounced") }
    FollowerSignup.confirm!(main, "bad@example.com")
    expect(bounced.reload.mailing_lists).to be_empty
  end

  it "says an old or made-up link no longer works, and one for an archived list" do
    get follow_signup_confirm_path(token: "nonsense")
    expect(response).to have_http_status(:ok)
    expect(doc.at_css("[data-follower-signup-confirmed='no']").text).to include("That link no longer works")

    token = FollowerSignup.token_for(kids, "late@example.com")
    travel_to(8.days.from_now) do
      get follow_signup_confirm_path(token: token)
      expect(doc.at_css("[data-follower-signup-confirmed='no']")).to be_present
    end
    kids.update!(archived_at: Time.current)
    get follow_signup_confirm_path(token: FollowerSignup.token_for(kids, "late@example.com"))
    expect(doc.at_css("[data-follower-signup-confirmed='no']")).to be_present
    expect(org.followers).to be_empty
  end
end
