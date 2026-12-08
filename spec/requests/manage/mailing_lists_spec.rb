# frozen_string_literal: true

require "rails_helper"

# Mailing lists (Pro, V1.1; Tim 2026-10-23): lists, adding people, sharing,
# where a list collects, segments, emails and settings, for an organization's
# managers on Pro.
RSpec.describe "Mailing lists", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:owner_person) { create(:person, user: owner, name: "Tim Owner").tap { |p| owner.update!(default_person: p) } }
  let!(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let(:details) { { newsletter_reply_to: "box@starsandgarters.example", email_mailing_address: "1 Main St, Chicago, IL 60601" } }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:main) { MailingList.main_for!(org) }

  def sign_in(user)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    post set_organization_path(id: org.id)
  end

  before { sign_in(owner) }

  # Following means on a list (Tim, 2026-11-13: "143 following you in all"
  # over one list of 71). A buyer who ticked nothing at checkout keeps a
  # follower row for what they bought and is on no list.
  it "counts only people on a list as following" do
    on_list = Follower.for!(org, "on@example.com", name: "On List")
    main.mailing_list_memberships.create!(follower: on_list)
    Follower.for!(org, "buyer@example.com", name: "Ticked Nothing", consented: false)

    get manage_mailing_lists_path
    expect(Nokogiri::HTML(response.body).at_css("[data-home-following]").text.squish).to start_with("Following you 1 ")
    get manage_newsletter_followers_path
    expect(Nokogiri::HTML(response.body).css("[data-followers] [data-follower]").map { |row| row.text.squish }).to contain_exactly(a_string_including("On List"))
  end

  it "has a home that starts with a first email, with the lists on Followers, and Newsletters in the Pro nav after Ticketing" do
    get manage_mailing_lists_path
    expect(response).to have_http_status(:ok)
    body = response.body
    home = Nokogiri::HTML(body)
    expect(home.at_css("[data-home-cards]").css("a").map { |a| a["href"] })
      .to eq([ manage_follower_email_start_path, manage_newsletter_followers_path, manage_segments_path, manage_newsletter_templates_path ])
    expect(home.at_css("[data-first-email]").text.squish).to include("Write your first email", "Nobody follows you yet.")
    # All four number boxes are drawn, the three about emails with a dash; no latest email.
    expect(home.at_css("[data-home-numbers]").css("[data-home-sent], [data-home-opened], [data-home-tickets]").map { |box| box.text.squish })
      .to eq([ "Sent in the last 90 days – No email has been sent yet.", "Opened, on average – How many people open your emails, and click a link.",
               "Tickets your emails sold – Tickets bought from the links in your emails." ])
    expect(home.at_css("[data-latest-email], [data-recent-emails], [data-home-new-followers], [data-home-not-sent]")).to be_nil
    expect(body).not_to include("Worth an email")

    get manage_newsletter_followers_path
    expect(response).to have_http_status(:ok)
    lists = Nokogiri::HTML(response.body).at_css("[data-lists]")
    expect(lists.text.squish).to include("Stars & Garters", "Main list", "New list")
    expect(lists.at_css("a[href='#{manage_mailing_list_path(main)}']")).to be_present
    labels = Nokogiri::HTML(body).css("nav a, aside a").map { |a| a.text.squish }
    expect(labels).to include("Newsletters")
    expect(labels.index("Ticketing")).to be < labels.index("Newsletters")
    expect(labels.index("Newsletters")).to be < labels.index("Staffing")
  end

  it "makes a list, adds one person, pastes many (checking first), and takes someone off" do
    post manage_mailing_lists_path, params: { mailing_list: { name: "Dan Feltey's shows" } }
    list = org.mailing_lists.find_by!(name: "Dan Feltey's shows")
    expect(response).to redirect_to(manage_mailing_list_path(list))

    # One person added by hand needs the same statement a paste does.
    post manage_mailing_list_followers_path(list), params: { name: "Rosa Delgado", email: "Rosa@Example.com" }
    expect(org.followers.find_by(email: "rosa@example.com")).to be_nil
    expect(flash[:alert]).to eq("Confirm this person signed up to hear from you before adding them.")
    post manage_mailing_list_followers_path(list), params: { name: "Rosa Delgado", email: "Rosa@Example.com", permission: "1" }
    rosa = org.followers.find_by!(email: "rosa@example.com")
    expect(rosa.follower_sources.last.added_by_person).to eq(owner_person)
    expect(list.followers).to include(rosa)
    expect(rosa.follower_sources.last.kind).to eq("manual")

    gone = Follower.for!(org, "gone@example.com", name: "Gone")
    gone.unsubscribe!
    EmailSuppression.suppress!("bounce@example.com", reason: "bounced")
    paste = "Rosa Delgado, rosa@example.com\nnew@example.com\nBen <gone@example.com>\nbounce@example.com\nnot an email"
    post manage_check_mailing_list_followers_path(list), params: { text: paste }
    expect(response.body).to include('data-follower-paste-addable="1"', "Already on it", "Unsubscribed: won&#39;t be added", "Bounced before")

    post manage_mailing_list_followers_path(list), params: { text: paste }
    expect(flash[:alert]).to include("signed up to hear from you")
    post manage_mailing_list_followers_path(list), params: { text: paste, permission: "1" }
    expect(flash[:notice]).to eq("Added 1 person to Dan Feltey's shows.")
    expect(list.followers.reload.pluck(:email)).to contain_exactly("rosa@example.com", "new@example.com")

    delete manage_mailing_list_follower_path(list, follower_id: rosa.id)
    expect(list.followers.reload.pluck(:email)).to eq([ "new@example.com" ])
  end

  # Tim 2026-10-29: Paste many didn't submit; Check had become a hidden gate.
  it "adds a paste without a Check first, and the Add people button isn't waiting on one" do
    list = org.mailing_lists.create!(name: "Dan Feltey's shows")
    get manage_mailing_list_path(list)
    add = Nokogiri::HTML(response.body).at_css("[data-follower-paste-target='addPaste'] button")
    expect(add["form"]).to eq("add-paste-form")
    expect(add["class"]).to include("disabled:opacity-50", "disabled:cursor-not-allowed")

    post manage_mailing_list_followers_path(list), params: { text: "Rosa Delgado, rosa@example.com\ntkwan@example.com", permission: "1" }
    expect(response).to redirect_to(manage_mailing_list_path(list))
    expect(flash[:notice]).to eq("Added 2 people to Dan Feltey's shows.")
    expect(list.followers.reload.pluck(:email)).to contain_exactly("rosa@example.com", "tkwan@example.com")
  end

  it "says so when a paste has nobody new to add, at Check and on Add" do
    list = org.mailing_lists.create!(name: "Dan Feltey's shows")
    list.mailing_list_memberships.create!(follower: Follower.for!(org, "rosa@example.com", name: "Rosa Delgado"))
    paste = "Rosa Delgado, rosa@example.com\nnot an email"

    post manage_check_mailing_list_followers_path(list), params: { text: paste }
    expect(response.body).to include('data-follower-paste-addable="0"', "Nobody new to add")

    expect {
      post manage_mailing_list_followers_path(list), params: { text: paste, permission: "1" }
    }.not_to change { list.mailing_list_memberships.count }
    expect(flash[:notice]).to eq("Nobody new to add (they were already on it, unsubscribed, bounced, or not an email).")
  end

  it "says when a Check finds new people, without the nothing-to-add note" do
    list = org.mailing_lists.create!(name: "Dan Feltey's shows")
    post manage_check_mailing_list_followers_path(list), params: { text: "new@example.com" }
    expect(response.body).to include('data-follower-paste-addable="1"')
    expect(response.body).not_to include("Nobody new to add")
  end

  it "shows a list with where it collects, who can see it, and the standard Actions box" do
    list = org.mailing_lists.create!(name: "Dan Feltey's shows")
    production = create(:production, organization: org, name: "Comedy Hour", production_type: "third_party")
    patch manage_mailing_list_productions_path(list), params: { production_ids: [ production.id ] }
    expect(list.productions.reload).to eq([ production ])

    get manage_mailing_list_path(list)
    doc = Nokogiri::HTML(response.body)
    expect(doc.at_css("[data-collects-from]").text).to include("Comedy Hour", "Contract", "Send me news about Dan Feltey's shows")
    expect(doc.at_css("[data-who-can-see]")).to be_nil # lists aren't shared outside the organization
    expect(response.body).not_to include("Change who can see it", "My Followers")
    expect(doc.at_css("[data-checkout-box]").text).to include("The box at checkout says", "Send me news about Dan Feltey's shows")
    # A contractor's mailing list is a box in Newsletters settings, never one of these lists.
    expect(response.body).not_to include("Choose a contractor")
    expect(response.body).to include("Choose productions", "Rename", "Ticketing checkout page", "Edit the text displayed on the checkout page", "Export", "Archive this list")
    # Renaming and the checkout page's text are two windows, each with its one field.
    expect(doc.css("#rename-modal input[type=text]").map { |i| i["name"] }).to eq([ "mailing_list[name]" ])
    expect(doc.css("#words-modal input[type=text]").map { |i| i["name"] }).to eq([ "mailing_list[checkout_words]" ])
    # The standard sub-page header: the breadcrumb line, not a big title.
    expect(response.body).to include(manage_mailing_lists_path, "Write an email")
  end

  it "adds someone from Contacts to a list" do
    person = create(:person, name: "Priya Shah", email: "priya@example.com")
    org.people << person
    get manage_contacts_person_path(person)
    expect(response.body).to include("Add to a mailing list")
    post manage_mailing_lists_add_person_path, params: { person_id: person.id, mailing_list_id: main.id }
    expect(org.followers.find_by(email: "priya@example.com")).to be_nil
    post manage_mailing_lists_add_person_path, params: { person_id: person.id, mailing_list_id: main.id, permission: "1" }
    follower = org.followers.find_by!(email: "priya@example.com")
    expect(main.followers).to include(follower)
    expect(follower.person).to eq(person)
    expect(follower.follower_sources.sole.kind).to eq("contacts")
  end

  it "archives a group list but never the main one" do
    list = org.mailing_lists.create!(name: "Old show")
    post manage_archive_mailing_list_path(list)
    expect(list.reload).to be_archived
    post manage_archive_mailing_list_path(main)
    expect(main.reload).not_to be_archived
  end

  it "keeps one organization's lists from another" do
    other = create(:organization, :pro, name: "Babs")
    their_list = MailingList.main_for!(other)
    get manage_mailing_list_path(their_list)
    expect(response).to have_http_status(:not_found)
  end

  it "saves the email look, the mailing address, and the checkout boxes" do
    # The look is Your look, under Templates; the mailing address and where
    # replies go stay in Newsletters settings, and saving them leaves the
    # look alone.
    patch manage_newsletter_look_path, params: { organization: { email_accent_color: "#1e3a8a", email_footer_line: "Comedy since 2019" } }
    patch manage_mailing_list_settings_look_path, params: { organization: { email_mailing_address: "1 Main St, Chicago, IL 60601" } }
    expect(org.reload.email_accent).to eq("#1e3a8a")
    expect(org.email_footer_line).to eq("Comedy since 2019")
    expect(org.email_postal_address).to eq("1 Main St, Chicago, IL 60601")

    patch manage_mailing_list_settings_checkout_path, params: { ticketing_profile: { follow_boxes_ticked: "0", follow_main_words: "Keep me posted" } }
    profile = TicketingProfile.for(org)
    expect(profile.follow_boxes_ticked).to be(false)
    expect(main.box_words).to eq("Keep me posted")

    patch manage_mailing_list_settings_look_path, params: { organization: { newsletter_reply_to: "not an address" } }
    expect(flash[:alert]).to eq("Enter a working email address for replies.")
    patch manage_mailing_list_settings_look_path, params: { organization: { newsletter_reply_to: "news@starsandgarters.example" } }
    expect(org.reload.newsletter_reply_address).to eq("news@starsandgarters.example")

    get manage_mailing_list_settings_path(section: "look")
    expect(response).to redirect_to(manage_mailing_list_settings_path(section: "replies"))
    %w[replies checkout emails].each do |section|
      get manage_mailing_list_settings_path(section: section)
      expect(response).to have_http_status(:ok)
    end
    # The section's old name still opens it.
    get manage_mailing_list_settings_path(section: "allowance")
    expect(response).to redirect_to(manage_mailing_list_settings_path(section: "emails"))
  end

  # The builder and its numbers have their own spec (segments_spec.rb).
  it "makes a segment and counts it live" do
    get manage_new_segment_path
    expect(response).to have_http_status(:ok)
    rule = { "match" => "all", "conditions" => [ { "type" => "times_at_least", "count" => 3, "target" => "any", "when" => "ever" } ] }
    post manage_segments_path, params: { segment: { name: "Front row", rule: rule.to_json } }
    segment = org.segments.find_by!(name: "Front row")
    expect(segment.rule).to eq(rule)
    get manage_segment_path(segment)
    expect(response).to have_http_status(:ok)

    main.mailing_list_memberships.create!(follower: Follower.for!(org, "a@example.com"))
    post manage_segments_count_path, params: { rule: { "conditions" => [ { "type" => "on_list", "list_id" => main.id } ] }.to_json }, as: :json
    expect(response.parsed_body["total"]).to eq(1)
  end

  describe "emails" do
    let!(:maria) { Follower.for!(org, "maria@example.com", name: "Maria Okafor").tap { |f| main.mailing_list_memberships.create!(follower: f) } }
    let!(:gone) { Follower.for!(org, "gone@example.com", name: "Gone").tap { |f| main.mailing_list_memberships.create!(follower: f); f.unsubscribe! } }

    it "writes a draft to the main list, reviews it with who gets it, sends it, and shows what it did" do
      post manage_follower_emails_path
      email = org.follower_emails.last
      expect(response).to redirect_to(manage_edit_follower_email_path(email))
      expect(email.list_ids).to eq([ main.id ])

      patch manage_follower_email_path(email), params: { follower_email: { subject: "November at Stars & Garters", body: "<p>Hi {{first_name}}, come see us.</p>" },
                                                         list_ids: [ main.id ], review: "1" }
      expect(response).to redirect_to(manage_edit_follower_email_path(email, review: 1))
      # The first send requests where replies go and a mailing address, once.
      get manage_edit_follower_email_path(email, review: 1)
      expect(response.body).to include("Before your first email", "Replies go to", "Mailing address", "Going out")
      expect(Nokogiri::HTML(response.body).at_css("[data-send-state=details]")).to be_present
      expect(Nokogiri::HTML(response.body).at_css("#deliver-form")).to be_nil
      patch manage_mailing_list_settings_replies_path, params: { email_id: email.id, newsletter_reply_to: "nope", email_mailing_address: "1 Main St" }
      expect(flash[:alert]).to eq("Enter a working email address for replies.")
      patch manage_mailing_list_settings_replies_path, params: details.merge(email_id: email.id)
      expect(response).to redirect_to(manage_edit_follower_email_path(email, review: 1))
      expect(org.reload.newsletter_reply_address).to eq("box@starsandgarters.example")

      get manage_edit_follower_email_path(email, review: 1)
      expect(response.body).to include("Going out", "Send it to 1 person", "1 of your 500 email credits", "Replies to", "box@starsandgarters.example")
      expect(response.body).not_to include("Before your first email")

      get manage_follower_email_preview_path(email)
      expect(response.body).to include("Hi Tim, come see us.", "Unsubscribe")

      post manage_follower_email_deliver_path(email)
      expect(email.reload.status).to eq("sending")
      expect(email.follower_email_deliveries.pluck(:email)).to eq([ "maria@example.com" ])
      perform_enqueued_jobs(only: FollowerEmailSendJob)
      expect(email.reload.status).to eq("sent")

      get manage_follower_email_path(email)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Where people clicked", "Tickets it sold", "Who got it")
      expect(Nokogiri::HTML(response.body).at_css("[data-cost-line]").text.squish).to eq("This email used 1 email credit, included in your plan.")
      get manage_mailing_lists_path
      home = Nokogiri::HTML(response.body)
      expect(home.at_css("[data-latest-email]").text.squish).to include("Your latest email", "November at Stars & Garters", "to 1 person", "See the full report", "It used 1 email credit.")
      expect(home.at_css("[data-recent-emails] a[href='#{manage_follower_email_path(email)}']").text).to eq("November at Stars & Garters")
      expect(home.at_css("[data-home-credits]").text.squish).to include("Email credits", "499", "499 are left of #{Date.current.strftime('%B')}'s 500 included email credits.")
    end

    it "announces a show with a starter draft and the show's block" do
      show = create(:show, production: create(:production, organization: org, name: "Laugh-Along, Live!"), date_and_time: 5.days.from_now.change(hour: 20))
      post manage_follower_emails_path(show_id: show.id)
      email = org.follower_emails.last
      expect(email.subject).to start_with("Laugh-Along, Live!:")
      # Its words, then the show, as blocks.
      expect(email.blocks.map { |block| block["type"] }).to eq(%w[text show])
      expect(email.blocks.first["html"]).to include("{{first_name}}")
      expect(email.shows).to eq([ show ])
    end

    it "never makes a draft from a GET, which the browser fetches before a click" do
      expect { get "/manage/newsletters/emails/new" }.not_to change(FollowerEmail, :count)
      # A new email begins on the page of starting points, which makes nothing.
      expect(response).to redirect_to(manage_follower_email_start_path)
      expect { get manage_follower_email_start_path }.not_to change(FollowerEmail, :count)
      # With no dates yet, only the starting points that need none.
      expect(response.body).to include("Monthly lineup", "A plain letter", "Blank")
      expect(response.body).not_to include("One show", "Thank you for coming")
      production = create(:production, organization: org, name: "Laugh-Along, Live!")
      create(:show, production: production, date_and_time: 3.days.from_now)
      create(:show, production: production, date_and_time: 3.days.ago)
      expect { get manage_follower_email_start_path }.not_to change(FollowerEmail, :count)
      expect(response.body).to include("Monthly lineup", "One show", "Just added", "Last chance", "Thank you for coming", "A plain letter")

      get manage_mailing_lists_path
      get manage_mailing_list_path(main)
      expect(FollowerEmail.count).to eq(0)
      doc = Nokogiri::HTML(response.body)
      # "Write an email" opens the starting points, aimed at this list.
      expect(doc.at_css("a[href='#{manage_follower_email_start_path(list_id: main.id)}']")).to be_present
      expect(doc.css("a[href*='/newsletters/emails/new']")).to be_empty
    end

    it "sends a test to the manager" do
      email = org.follower_emails.create!(subject: "Hello", body: "<p>Hi</p>", targets: { "list_ids" => [ main.id ] }, created_by: owner)
      expect { post manage_follower_email_test_path(email) }.to have_enqueued_mail(FollowerMailer, :test_email)
    end
  end

  describe "who can't" do
    it "keeps a production team member out" do
      member = create(:user, password: password)
      create(:organization_role, user: member, organization: org, company_role: "member")
      delete session_path rescue nil
      sign_in(member)
      get manage_mailing_lists_path
      expect(response.body).not_to include("Change who can see it")
      expect(response).not_to have_http_status(:ok)
    end
  end
end
