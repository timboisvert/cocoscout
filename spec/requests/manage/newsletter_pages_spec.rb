# frozen_string_literal: true

require "rails_helper"

# The Newsletters redesign's pages (Tim, 2026-12-07: "Build them all"): the
# home, the list of emails, Followers, and Email credits. A sent email's
# report is in newsletter_composer_spec.
RSpec.describe "The Newsletters pages", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:owner_person) { create(:person, user: owner, name: "Ronnie Vale").tap { |person| owner.update!(default_person: person) } }
  let!(:org) do
    create(:organization, :pro, name: "Stars & Garters", owner: owner, newsletter_reply_to: "box@starsandgarters.example",
                                email_mailing_address: "1 Main St, Chicago, IL 60601")
  end
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:main) { MailingList.main_for!(org) }
  let(:blocks) { [ { "id" => "t", "type" => "text", "html" => %(<div>Hi. <a href="https://example.com/news">Read our news</a></div>) } ] }

  def doc = Nokogiri::HTML(response.body)

  def follower(address, kind: nil, at: Time.current, name: nil)
    Follower.for!(org, address, name: name).tap do |one|
      one.update_columns(created_at: at)
      main.mailing_list_memberships.create!(follower: one)
      one.follower_sources.create!(kind: kind, occurred_at: at) if kind
    end
  end

  def sent(subject, at:, to:, opened: 0, clicked: 0, paid: 0)
    email = org.follower_emails.create!(subject: subject, blocks: blocks, targets: { "list_ids" => [ main.id ] }, created_by: owner, status: "sent",
                                        sent_at: at, sent_by: owner, recipient_count: to.size, paid_emails_used: paid)
    link = email.follower_email_links.create!(url: "https://example.com/news", position: 0)
    to.each_with_index do |one, index|
      copy = email.follower_email_deliveries.create!(follower: one, email: one.email, status: "delivered", sent_at: at, delivered_at: at,
                                                     opened_at: (at + 1.hour if index < opened))
      FollowerEmailTracking.clicked!(copy, link) if index < clicked
    end
    email
  end

  def draft(subject, **attrs)
    org.follower_emails.create!({ subject: subject, blocks: blocks, targets: { "list_ids" => [ main.id ] }, created_by: owner }.merge(attrs))
  end

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    post set_organization_path(id: org.id)
  end

  describe "the home" do
    let!(:people) do
      [ follower("maria@example.com", kind: "checkout", at: 3.days.ago, name: "Maria Okafor"),
        follower("ben@example.com", kind: "signup", at: 10.days.ago, name: "Ben Ito"),
        follower("rosa@example.com", kind: "manual", at: 80.days.ago, name: "Rosa Delgado"),
        follower("dana@example.com", kind: "checkout", at: 80.days.ago, name: "Dana Whitfield") ]
    end

    it "shows four numbers, the latest email as four bars, the recent ones, email credits, new followers, and what isn't sent yet" do
      earlier = sent("December at Stars & Garters", at: 20.days.ago, to: people, opened: 2, clicked: 1)
      latest = sent("This weekend", at: 2.days.ago, to: people, opened: 3, clicked: 2)
      waiting = draft("Burlesque in January", status: "scheduled", scheduled_at: 3.days.from_now, scheduled_by: owner)
      unfinished = draft("New year, new shows")

      get manage_mailing_lists_path
      expect(response).to have_http_status(:ok)
      numbers = doc.at_css("[data-home-numbers]")
      expect(numbers.at_css("[data-home-following]").text.squish).to eq("Following you 4 2 new in the last 30 days")
      expect(numbers.at_css("[data-home-sent]").text.squish).to eq("Sent in the last 90 days 2 emails, to 8 people in all")
      # The average of each email's own rate: 50% and 75% opened, 25% and 50% clicked.
      expect(numbers.at_css("[data-home-opened]").text.squish).to eq("Opened, on average 63% 38% clicked a link, over the last 90 days")
      expect(numbers.at_css("[data-home-tickets]").text.squish).to eq("Tickets your emails sold 0 $0 from emails sent in the last 90 days")

      card = doc.at_css("[data-latest-email]")
      expect(card.text.squish).to include("Your latest email", "This weekend", "to 4 people")
      expect(card.at_css("a[href='#{manage_follower_email_path(latest)}']").text.squish).to eq("See the full report")
      expect(card.css("[data-latest-bar]").map { |bar| [ bar["data-latest-bar"], bar.text.squish ] })
        .to eq([ [ "delivered", "Delivered 4 100%" ], [ "opened", "Opened 3 75%" ], [ "clicked", "Clicked 2 50%" ], [ "bought", "Bought tickets 0 people" ] ])
      # Every bar says what it is when pointed at.
      expect(card.css("[data-latest-bar] [title]").map { |bar| bar["title"] })
        .to eq([ "Delivered: 4 of 4 sent", "Opened: 3 of 4 that arrived", "Clicked: 2 of 4 that arrived", "Bought tickets: 0 people of 4 sent" ])
      expect(card.at_css("[data-latest-line]").text.squish).to include("It used 4 email credits.")
      expect(card.at_css("form[action='#{manage_follower_email_resend_path(latest)}']").text.squish).to eq("Send again to the 1 who didn't open")

      recent = doc.at_css("[data-recent-emails]")
      expect(recent.css("tbody tr").map { |row| row.css("td").map { |cell| cell.text.squish } })
        .to eq([ [ "This weekend", newsletter_day(latest.sent_at), "4", "75%", "50%", "0" ],
                 [ "December at Stars & Garters", newsletter_day(earlier.sent_at), "4", "50%", "25%", "0" ] ])
      expect(recent.at_css("a[href='#{manage_follower_emails_path}']").text.squish).to eq("See all emails")

      credits = doc.at_css("[data-home-credits]")
      expect(credits.text.squish).to include("Email credits", "Purchase more")
      # "Purchase more" opens the purchase right here, and the window leads to the Email credits page.
      expect(credits.at_css("button[data-modal-id='buy-emails-modal']").text.squish).to eq("Purchase more")
      expect(credits.at_css("a[href='#{manage_email_credits_path}']")).to be_nil
      expect(doc.at_css("#buy-emails-modal a[href='#{manage_email_credits_path}']").text.squish).to eq("Open Email credits")
      expect(doc.at_css("#buy-emails-modal")["class"]).to include("hidden")

      growing = doc.at_css("[data-home-new-followers]")
      expect(growing.css("[title]").size).to eq(8)
      expect(growing.css("[title]").map { |bar| bar["title"] }).to include(a_string_ending_with(": 1 new follower"))
      expect(growing.at_css("[data-home-new-places]").text).to eq("Of the 2 people who joined in the last 30 days, 1 joined at your checkout and 1 joined on your sign-up page.")

      waiting_card = doc.at_css("[data-home-not-sent]")
      expect(waiting_card.at_css("a[data-scheduled-email='#{waiting.id}']")["href"]).to eq(manage_follower_email_path(waiting))
      expect(waiting_card.at_css("a[data-draft-email='#{unfinished.id}']")["href"]).to eq(manage_edit_follower_email_path(unfinished))
      expect(waiting_card.text.squish).to include("Burlesque in January Scheduled for", "New year, new shows Draft", "started by Ronnie Vale")

      # What left the home: the lists, the segments, the price paragraph, and "Worth an email".
      expect(doc.at_css("[data-lists], [data-segments], [data-worth-an-email], [data-emails]:not(input)")).to be_nil
      expect(doc.at_css("[data-module-header] a[href='#{manage_mailing_list_settings_path}']").text.squish).to eq("Settings")
    end

    it "is one card before the first email, with where the followers joined" do
      get manage_mailing_lists_path
      first = doc.at_css("[data-first-email]")
      expect(first.text.squish).to include("Write your first email", "Of the 4 people following you, 2 joined at your checkout, 1 joined on your sign-up page, and 1 was added by hand.",
                                           "See your followers")
      expect(first.at_css("a[href='#{manage_follower_email_start_path}']")).to be_present
      # The number boxes are all there, with a dash where there is nothing to count yet.
      expect(doc.at_css("[data-home-sent]")["data-home-sent"]).to eq("not-yet")
      expect(doc.css("[data-home-sent], [data-home-opened], [data-home-tickets]").map { |box| box.at_css(".text-3xl").text }).to eq(%w[– – –])
      expect(doc.at_css("[data-latest-email], [data-recent-emails]")).to be_nil
    end

    it "has the section's pages in one row that opens a sheet, on the home and on each of its pages" do
      pages = [ manage_mailing_lists_path, manage_follower_emails_path, manage_newsletter_followers_path, manage_segments_path,
                manage_newsletter_templates_path, manage_email_credits_path, manage_mailing_list_settings_path ]
      { manage_mailing_lists_path => "Home", manage_follower_emails_path => "Emails", manage_newsletter_followers_path => "Followers",
        manage_email_credits_path => "Email credits" }.each do |path, name|
        get path
        expect(response).to have_http_status(:ok)
        sheet = doc.at_css("#newsletter-sections-sheet")
        expect(sheet.css("a").map { |a| a["href"] }).to eq(pages)
        expect(sheet.at_css("a[aria-current=page]").text.squish).to eq(name)
      end
    end
  end

  describe "the list of emails" do
    let!(:people) { [ follower("maria@example.com", name: "Maria Okafor"), follower("ben@example.com", name: "Ben Ito") ] }

    it "is one table that filters by sent, scheduled, and drafts, where a row opens its report or the editor" do
      first = sent("December at Stars & Garters", at: 20.days.ago, to: people, opened: 1)
      second = sent("This weekend", at: 2.days.ago, to: people, opened: 2, clicked: 1)
      waiting = draft("Burlesque in January", status: "scheduled", scheduled_at: 3.days.from_now, scheduled_by: owner)
      unfinished = draft("New year, new shows")
      FollowerWelcome.email_for(org, created_by: owner)

      get manage_follower_emails_path
      expect(response).to have_http_status(:ok)
      expect(doc.css("[data-emails] thead th").map { |cell| cell.text.squish }).to eq(%w[Email When To Opened Clicked Tickets])
      rows = doc.css("[data-emails] tbody tr")
      expect(rows.map { |row| [ row["data-email-row"], row.at_css("a")["href"] ] })
        .to eq([ [ "scheduled", manage_follower_email_path(waiting) ], [ "draft", manage_edit_follower_email_path(unfinished) ],
                 [ "sent", manage_follower_email_path(second) ], [ "sent", manage_follower_email_path(first) ] ])
      expect(rows[2].css("td").map { |cell| cell.text.squish }).to eq([ "This weekend", newsletter_day(second.sent_at), "2", "100%", "50%", "0" ])
      expect(rows[0].css("td").map { |cell| cell.text.squish }.first(3)).to eq([ "Burlesque in January Scheduled", "Sends #{newsletter_time(waiting.scheduled_at)}", "2" ])
      # A draft has nobody yet.
      expect(rows[1].css("td")[2].text.squish).to eq("")
      expect(response.body).to include("Sent (2)", "Scheduled (1)", "Drafts (1)")
      expect(response.body).not_to include("Welcome to Stars")
      expect(doc.css("a[href='#{manage_follower_emails_compare_path}']").map { |a| a.text.squish }).to include("Compare")

      get manage_follower_emails_path(show: "drafts")
      expect(doc.css("[data-emails] tbody tr").map { |row| row["data-email-row"] }).to eq(%w[draft])
      get manage_follower_emails_path(show: "sent")
      expect(doc.css("[data-emails] tbody tr").map { |row| row["data-email-row"] }).to eq(%w[sent sent])
      get manage_follower_emails_path(show: "scheduled")
      expect(doc.css("[data-emails] tbody tr").map { |row| row["data-email-row"] }).to eq(%w[scheduled])
    end

    it "still makes a draft from a POST to the same address, and has an honest empty page" do
      get manage_follower_emails_path
      expect(response.body).to include("No emails yet")
      expect { post manage_follower_emails_path }.to change { org.follower_emails.newsletters.count }.by(1)
      expect(response).to redirect_to(manage_edit_follower_email_path(org.follower_emails.last))
    end

    it "keeps another organization's emails off the list" do
      other = create(:organization)
      other.follower_emails.create!(subject: "Theirs", blocks: blocks, status: "sent", sent_at: 1.day.ago)
      get manage_follower_emails_path
      expect(response.body).not_to include("Theirs")
    end
  end

  describe "Followers" do
    it "lists the places people joined, the lists, and the followers, with one Joined from dropdown" do
      maria = follower("maria@example.com", kind: "checkout", at: 3.days.ago, name: "Maria Okafor")
      follower("ben@example.com", kind: "signup", at: 10.days.ago, name: "Ben Ito")
      follower("rosa@example.com", kind: "manual", at: 80.days.ago, name: "Rosa Delgado")
      follower("dana@example.com", kind: "checkout", at: 70.days.ago, name: "Dana Whitfield")
      follower("gone@example.com", kind: "checkout", name: "Gone Away").unsubscribe!
      kids = org.mailing_lists.create!(name: "Kids' shows", kind: "group")
      kids.mailing_list_memberships.create!(follower: maria)

      get manage_newsletter_followers_path
      expect(response).to have_http_status(:ok)
      join = doc.at_css("[data-where-people-join]")
      expect(join.text.squish).to include("Where people join your list", "4 following you")
      expect(join.css("[data-place]").map { |row| [ row["data-place"], row.at_css(".tabular-nums").text ] }).to eq([ %w[checkout 2], %w[signup 1], %w[hand 1] ])
      expect(join.at_css("[data-place=signup] a[href='#{manage_signup_page_path}']").text.squish).to eq("See the page")

      lists = doc.at_css("[data-lists]")
      expect(lists.css("a").map { |a| a["href"] }).to include(manage_mailing_list_path(main), manage_mailing_list_path(kids))
      expect(lists.text.squish).to include("Kids' shows", "New list")
      expect(doc.at_css("#new-list-modal form[action='#{manage_mailing_lists_path}']")).to be_present

      table = doc.at_css("[data-followers]")
      expect(table.css("tbody tr").map { |row| row.css("td").map { |cell| cell.text.squish } }).to eq([
        [ "Maria Okafor", "maria@example.com", newsletter_day(3.days.ago), "Your checkout" ],
        [ "Ben Ito", "ben@example.com", newsletter_day(10.days.ago), "Your sign-up page" ],
        [ "Dana Whitfield", "dana@example.com", newsletter_day(70.days.ago), "Your checkout" ],
        [ "Rosa Delgado", "rosa@example.com", newsletter_day(80.days.ago), "Added by hand" ]
      ])

      # One dropdown for every place, never a pill for each.
      filter = doc.at_css("[data-followers-table] [data-controller=dropdown]")
      expect(filter.parent.text.squish).to start_with("Joined from Everywhere · 4")
      expect(filter.css("a").map { |a| [ a.text.squish, a["href"] ] })
        .to eq([ [ "Everywhere · 4", manage_newsletter_followers_path(from: "") ], [ "Your checkout · 2", manage_newsletter_followers_path(from: "checkout") ],
                 [ "Your sign-up page · 1", manage_newsletter_followers_path(from: "signup") ], [ "Added by hand · 1", manage_newsletter_followers_path(from: "hand") ] ])

      get manage_newsletter_followers_path(from: "checkout")
      expect(doc.css("[data-followers] tbody tr td:first-child").map { |cell| cell.text.squish }).to eq([ "Maria Okafor", "Dana Whitfield" ])
      get manage_newsletter_followers_path(q: "rosa")
      expect(doc.css("[data-followers] tbody tr td:first-child").map { |cell| cell.text.squish }).to eq([ "Rosa Delgado" ])

      # The old address of a list still opens it.
      get "/manage/newsletters/#{kids.id}"
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Kids&#39; shows", "Maria Okafor")
    end

    it "has no Joined from filter when everyone joined in one place" do
      follower("maria@example.com", kind: "checkout", name: "Maria Okafor")
      follower("dana@example.com", kind: "checkout", name: "Dana Whitfield")
      get manage_newsletter_followers_path
      expect(doc.css("[data-followers] tbody tr").size).to eq(2)
      expect(doc.at_css("[data-followers-table] [data-controller=dropdown]")).to be_nil
      expect(response.body).not_to include("Joined from")
    end

    it "has an honest empty page, and sends a list that can't be made back here" do
      get manage_newsletter_followers_path
      expect(doc.at_css("[data-where-people-join]").text.squish).to include("Nobody follows you yet")
      expect(doc.at_css("[data-followers]")).to be_nil
      post manage_mailing_lists_path, params: { mailing_list: { name: "" } }
      expect(response).to redirect_to(manage_newsletter_followers_path)
    end
  end

  describe "Email credits" do
    let!(:people) { [ follower("maria@example.com", name: "Maria Okafor"), follower("ben@example.com", name: "Ben Ito") ] }

    it "shows what there is, everything that added or used email credits, and how to purchase more" do
      first = sent("December at Stars & Garters", at: 20.days.ago, to: people)
      pack = org.follower_email_blocks.create!(bought_by: owner, emails: 2_000, price_cents: 1_000)
      pack.update_columns(created_at: 12.days.ago)
      second = sent("This weekend", at: 2.days.ago, to: people, paid: 1)

      get manage_email_credits_path
      expect(response).to have_http_status(:ok)
      expect(doc.at_css("title").text).to include("Email credits")
      tiles = doc.at_css("[data-credit-tiles]")
      expect(tiles.at_css("[data-credits-left]").text.squish).to eq("Email credits #{number(FollowerEmailAllowance.new(org).left)} One credit sends one email to one person.")
      expect(tiles.at_css("[data-credits-included]").text.squish).to start_with("Included in #{Date.current.strftime('%B')}")
      expect(tiles.at_css("[data-credits-bought]").text.squish).to eq("Purchased 1,999 These never expire.")

      history = doc.at_css("[data-credit-history]")
      expect(history.css("thead th").map { |cell| cell.text.squish }).to eq([ "Date", "What happened", "Email credits", "Purchased, left after" ])
      expect(history.css("tbody tr").map { |row| [ row["data-credit-line"] ] + row.css("td").map { |cell| cell.text.squish } }).to eq([
        [ "sent", newsletter_day(second.sent_at), "Sent “This weekend” to 2 people 1 included, 1 purchased See its report", "−2", "1,999" ],
        [ "bought", newsletter_day(pack.created_at), "Purchased 2,000 email credits $10.00 on your monthly bill, by Ronnie Vale", "+2,000", "2,000" ],
        [ "sent", newsletter_day(first.sent_at), "Sent “December at Stars & Garters” to 2 people All included in your plan See its report", "−2", "0" ]
      ])
      expect(history.at_css("tbody a[href='#{manage_follower_email_path(second)}']").text.squish).to eq("See its report")
      expect(history.at_css("[data-bought-balance-note]").text.squish).to start_with("The last number on each line counts only the email credits you purchased")

      get manage_email_credits_path(show: "bought")
      expect(doc.css("[data-credit-history] tbody tr").map { |row| row["data-credit-line"] }).to eq(%w[bought])
      get manage_email_credits_path(show: "sent")
      expect(doc.css("[data-credit-history] tbody tr").map { |row| row["data-credit-line"] }).to eq(%w[sent sent])

      # Purchasing is drawn in the page, beside the History: the sizes, the
      # picture of what is left, and the button, with no window to open.
      box = doc.at_css("[data-purchase-credits]")
      expect(box["data-purchase-credits"]).to eq("bill")
      expect(box.text.squish).to start_with("Purchase email credits")
      expect(box.css("input[name=packs]").map { |size| [ size["value"], size["data-price"] ] }).to eq([ %w[1 $5], %w[2 $10], %w[5 $25] ])
      expect(box.at_css("[data-emails-meter]")).to be_present
      expect(box.at_css("button[type=submit][form='buy-emails-modal-form']").text.squish).to eq("Add 1,000 email credits")
      expect(doc.at_css("#buy-emails-modal")).to be_nil
      expect(doc.css("button[data-modal-id='buy-emails-modal']")).to be_empty
      expect(doc.at_css("#buy-emails-modal-form input[name=return_to]")["value"]).to eq("credits")
      post manage_email_packs_path, params: { packs: 1, return_to: "credits" }
      expect(response).to redirect_to(manage_email_credits_path)
      expect(flash[:notice]).to eq("1,000 email credits added. $5 goes on your next monthly bill.")

      # Emails sent by month: one bar per month, each saying what it is.
      get manage_email_credits_path
      months = doc.at_css("[data-sent-by-month]")
      expect(months.css("[title]").size).to eq(4)
      expect(months.css("[title]").map { |bar| bar["title"] }.join(" ")).to include("emails sent", "so far")
    end

    it "links a purchase paid by card to its receipt, and has no balance column when nothing was ever bought" do
      sent("December at Stars & Garters", at: 20.days.ago, to: people)
      get manage_email_credits_path
      expect(doc.css("[data-credit-history] thead th").map { |cell| cell.text.squish }).to eq([ "Date", "What happened", "Email credits" ])
      expect(doc.at_css("[data-bought-balance-note]")).to be_nil

      org.follower_email_blocks.create!(bought_by: owner, emails: 1_000, price_cents: 1_000, paid_by: "card", receipt_url: "https://pay.example/receipts/1")
      get manage_email_credits_path
      line = doc.at_css("[data-credit-history] tr[data-credit-line=bought]")
      expect(line.text.squish).to include("Purchased 1,000 email credits", "$10.00 paid by card, by Ronnie Vale", "Receipt")
      expect(line.at_css("a[href='https://pay.example/receipts/1']")).to be_present
    end

    it "is for owners and managers" do
      member = create(:user, password: password)
      create(:organization_role, user: member, organization: org, company_role: "member")
      delete session_path rescue nil
      post handle_signin_path, params: { email_address: member.email_address, password: password }
      post set_organization_path(id: org.id)
      get manage_email_credits_path
      expect(response).not_to have_http_status(:ok)
    end
  end

  describe "the words in seeded templates" do
    it "are changed in place to email credits, and changed back" do
      require Rails.root.join("db/migrate/20261207170000_email_credits_in_newsletter_templates")
      missed = ContentTemplate.find_by!(key: "newsletter_scheduled_missed")
      bought = ContentTemplate.find_by!(key: "superadmin_follower_email_block_bought")
      missed.update_columns(body: "<p>{{reason}}</p><p>Our own words. Nothing was sent, and no emails were used.</p>")
      bought.update_columns(subject: "{{organization_name}} bought {{emails}} emails for Newsletters for {{price}}")

      migration = EmailCreditsInNewsletterTemplates.new
      migration.up
      expect(missed.reload.body).to eq("<p>{{reason}}</p><p>Our own words. Nothing was sent, and no email credits were used.</p>")
      expect(bought.reload.subject).to eq("{{organization_name}} bought {{emails}} email credits for Newsletters for {{price}}")
      migration.up
      expect(missed.reload.body).to include("no email credits were used")
      migration.down
      expect(missed.reload.body).to include("no emails were used")
    end
  end

  def number(value) = ActiveSupport::NumberHelper.number_to_delimited(value)

  def newsletter_day(time)
    local = time.in_time_zone(org.time_zone.presence || "Central Time (US & Canada)")
    local.strftime(local.year == Time.current.in_time_zone(local.time_zone).year ? "%B %-d" : "%B %-d, %Y")
  end

  def newsletter_time(time)
    time.in_time_zone(org.time_zone.presence || "Central Time (US & Canada)").strftime("%A, %B %-d at %-l:%M %p")
  end
end
