# frozen_string_literal: true

require "rails_helper"

# The newsletter tool (newsletters plan, steps 4, 6, and 7): an email built
# from blocks and saved as it is typed, who it goes to and when, and what
# it did once it was sent.
RSpec.describe "The newsletter composer", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:owner_person) { create(:person, user: owner, name: "Tim Owner").tap { |p| owner.update!(default_person: p) } }
  let!(:org) do
    create(:organization, :pro, name: "Stars & Garters", owner: owner, newsletter_reply_to: "box@starsandgarters.example",
                                email_mailing_address: "1 Main St, Chicago, IL 60601")
  end
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:main) { MailingList.main_for!(org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:production) { create(:production, organization: org, name: "Laugh-Along, Live!") }
  let(:show) { create(:show, production: production, date_and_time: 5.days.from_now.change(hour: 20)) }
  let!(:listing) { TicketListing.create!(show: show, status: "on_sale") }

  def on_list(email, name = nil, list: main)
    Follower.for!(org, email, name: name).tap { |f| list.mailing_list_memberships.find_or_create_by!(follower: f) }
  end

  def draft(blocks = [ { "id" => "a1", "type" => "text", "html" => "<div>Hi {{first_name|friend}}!</div>" } ], **attrs)
    org.follower_emails.create!({ subject: "November", blocks: blocks, targets: { "list_ids" => [ main.id ] }, created_by: owner }.merge(attrs))
  end

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    post set_organization_path(id: org.id)
    ActionMailer::Base.deliveries.clear
  end

  describe "starting an email" do
    it "lays a starting point out in blocks, and copies one already sent" do
      post manage_follower_emails_path, params: { start: "this_month" }
      email = org.follower_emails.last
      expect(email.subject).to eq("This month at Stars & Garters")
      expect(email.blocks.map { |block| block.slice("type", "mode", "days") }).to eq([ { "type" => "text" }, { "type" => "shows", "mode" => "upcoming", "days" => 30 } ])

      # "Thank you for coming" goes to the people who bought tickets to it.
      post manage_follower_emails_path, params: { start: "thank_you", show_id: show.id }
      thanks = org.follower_emails.last
      expect(thanks.subject).to eq("Thank you for coming to Laugh-Along, Live!")
      expect(thanks.targets).to include("bought_production_ids" => [ production.id ], "list_ids" => [])

      # A starting point about a date, with no date, is a plain letter.
      post manage_follower_emails_path, params: { start: "announce" }
      expect(org.follower_emails.last.blocks.map { |block| block["type"] }).to eq(%w[text])

      sent = draft(status: "sent", sent_at: 1.day.ago)
      get manage_follower_email_start_path
      expect(response.body).to include("Or start from one you sent", "November")
      post manage_follower_emails_path, params: { from_id: sent.id }
      copy = org.follower_emails.last
      expect(copy).to have_attributes(subject: "November", status: "draft")
      expect(copy.blocks.first["html"]).to eq(sent.blocks.first["html"])
      expect(copy.blocks.first["id"]).not_to eq("a1")
    end
  end

  describe "the new email page" do
    it "lists the dates coming up to tick, with what is known about each, and every template" do
      listing.ticket_tiers.create!(name: "General admission", price_cents: 2500, quantity: 40)
      later = create(:show, production: create(:production, organization: org, name: "Rising Stars", genre: "standup"), date_and_time: 60.days.from_now)
      production.update!(genre: "improv")
      get manage_follower_email_start_path
      expect(response).to have_http_status(:ok)
      doc = Nokogiri::HTML(response.body)
      rows = doc.css("[data-email-start-target='row']")
      expect(rows.map { |row| [ row["data-show-id"], row["data-genre"] ] }).to eq([ [ show.id.to_s, "improv" ], [ later.id.to_s, "standup" ] ])
      expect(rows.first.text.squish).to include("Laugh-Along, Live!", show.date_and_time.strftime("%A, %B %-d at %-l:%M %p"), "40 seats left", "On sale")
      expect(rows.last.text.squish).not_to include("seats left", "On sale")
      expect(doc.css("[data-email-start-target='kind']").map(&:text)).to eq([ "Everything", "Improv", "Standup" ])
      expect(doc.css("[data-email-start-target='within']").map(&:text)).to include("The next 6 weeks", "Everything coming up")
      expect(response.body).to include("Start from your upcoming shows", "Tick the dates this email is about.", "Or start from a template", "All templates")
      expect(doc.css("[data-templates] [data-template]").map { |card| card["data-template"] })
        .to eq(%w[announce this_month just_added last_chance plain blank])
      # Nothing to suggest, so the row of suggestions isn't there at all.
      expect(doc.at_css("[data-worth-an-email]")).to be_nil
      # "Thank you for coming" needs a date that has happened, and there is none.
      expect(response.body).not_to include("Thank you for coming")
    end

    it "offers a suggestion as a small button that ticks its date" do
      on_list("maria@example.com")
      listing.ticket_tiers.create!(name: "General admission", price_cents: 2500, quantity: 40)
      get manage_follower_email_start_path
      chip = Nokogiri::HTML(response.body).at_css("[data-worth-an-email] [data-suggestion]")
      expect(chip["data-show-id"]).to eq(show.id.to_s)
      expect(chip.text.squish).to include("Laugh-Along, Live!", "has plenty of seats left")
    end

    it "starts one ticked date as an announcement, several as a lineup, and Blank with nothing" do
      second = create(:show, production: production, date_and_time: 9.days.from_now.change(hour: 20))
      theirs = create(:show, production: create(:production, organization: create(:organization)))

      post manage_follower_emails_path, params: { show_ids: [ show.id ], suggestion_key: "slow-#{show.id}" }
      one = org.follower_emails.last
      expect(one.blocks.map { |block| block["type"] }).to eq(%w[text show])
      expect(one.blocks.last["show_id"]).to eq(show.id)
      expect(one).to have_attributes(suggestion_key: "slow-#{show.id}", subject: "Laugh-Along, Live!: #{show.date_and_time.strftime('%A, %B %-d')}")

      post manage_follower_emails_path, params: { show_ids: [ second.id, show.id, theirs.id ] }
      lineup = org.follower_emails.last
      expect(lineup.subject).to eq("Coming up at Stars & Garters")
      expect(lineup.blocks.last).to include("type" => "shows", "mode" => "pick", "show_ids" => [ show.id, second.id ])
      expect(lineup.targets).to include("list_ids" => [ main.id ])

      post manage_follower_emails_path, params: { start: "blank" }
      expect(org.follower_emails.last).to have_attributes(subject: nil, blocks: [])
    end
  end

  describe "writing" do
    it "draws every block, a template for each kind, the audience, and the preview" do
      email = draft([ { "id" => "a1", "type" => "heading", "text" => "Big news" }, { "id" => "a2", "type" => "show", "show_id" => show.id } ])
      get manage_edit_follower_email_path(email)
      expect(response).to have_http_status(:ok)
      doc = Nokogiri::HTML(response.body)
      expect(doc.css("#follower-email-form [data-email-composer-target='block']").map { |card| card["data-block-type"] }).to eq(%w[heading show])
      expect(doc.css("template[data-email-composer-target='template']").map { |template| template["data-kind"] }).to eq(EmailBlocks::NEWSLETTER)
      expect(doc.at_css("input[name='blocks[a1][text]']")["value"]).to eq("Big news")
      expect(doc.at_css("select[name='blocks[a2][show_id]'] option[selected]")["value"]).to eq(show.id.to_s)
      expect(response.body).to include("Ready-made", "New since your last email", "Leave out", "Anyone who already has tickets to a show in this email",
                                       "Put it in", "Dark mode", "In the inbox", "Send a test")
    end

    it "saves as it is typed, keeping only blocks it knows, in the order given, with their fields cleaned" do
      email = draft
      other = create(:show, production: create(:production, organization: create(:organization)))
      patch manage_follower_email_path(email, format: :json), params: {
        follower_email: { subject: "December", preheader: "What's on" },
        list_ids: [ main.id ], ready: %w[came nonsense], exclude_has_tickets: "1", exclude_emailed_days: "7",
        block_order: %w[b2 b1 b3 b4 b5],
        blocks: {
          "b1" => { type: "text", html: %(<h1>Hello</h1><p onclick="x()">Hi <a href="javascript:alert(1)">there</a> <a href="https://example.com/a">ok</a></p><script>bad()</script>) },
          "b2" => { type: "heading", text: "  Big   news  " },
          "b3" => { type: "shows", mode: "pick", show_ids: [ show.id, other.id ], days: "45" },
          "b4" => { type: "button", label: "Go", url: "example.com/tickets" },
          "b5" => { type: "masthead", issue: "Not for an organization" }
        }
      }
      expect(response.parsed_body).to include("saved" => true, "count_words" => "0 people")
      email.reload
      expect(email).to have_attributes(subject: "December", preheader: "What's on")
      expect(email.blocks.map { |block| block["type"] }).to eq(%w[heading text shows button])
      heading, words, shows, button = email.blocks
      expect(heading["text"]).to eq("Big news")
      expect(words["html"]).to include("<h2>Hello</h2>", %(href="https://example.com/a"))
      expect(words["html"]).not_to include("onclick", "javascript:", "<script", "bad()")
      expect(shows).to include("show_ids" => [ show.id ], "days" => 30)
      expect(button["url"]).to eq("https://example.com/tickets")
      expect(email.targets).to include("ready" => [ "came" ], "exclude_has_tickets" => true, "exclude_emailed_days" => 7)
    end

    it "keeps a picture for an image block, and refuses anything that isn't one" do
      email = draft
      post manage_follower_email_images_path(email), params: { image: fixture_file_upload("test_image.png", "image/png") }
      answer = response.parsed_body
      expect(answer["id"]).to eq(email.images.blobs.sole.id)
      patch manage_follower_email_path(email, format: :json), params: { block_order: %w[p1 p2], blocks: {
        "p1" => { type: "image", image_id: answer["id"], alt: "The cast on stage" }, "p2" => { type: "image", image_id: 999_999 }
      } }
      expect(email.reload.blocks.map { |block| block["image_id"] }).to eq([ answer["id"], nil ])
      get manage_follower_email_preview_path(email)
      expect(response.body).to include(%(alt="The cast on stage"))

      post manage_follower_email_images_path(email), params: { image: fixture_file_upload("test_image.png", "text/html") }
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "previews it as a reader gets it: as a follower, with the word for a missing name, and in dark mode" do
      email = draft([ { "id" => "a1", "type" => "text", "html" => "<div>Hi {{first_name|friend}}!</div>" },
                      { "id" => "a2", "type" => "show", "show_id" => show.id, "words" => "Our next one" },
                      { "id" => "a3", "type" => "quote", "text" => "A riot", "by" => "The Reader" },
                      { "id" => "a4", "type" => "discount", "code" => "FRIENDS10", "show_id" => show.id, "words" => "Ten percent off" } ])
      maria = on_list("maria@example.com", "Maria Okafor")
      nameless = on_list("nobody@example.com")
      get manage_follower_email_preview_path(email, follower_id: maria.id)
      expect(response.body).to include("Hi Maria!", "Our next one", "Laugh-Along, Live!", "Buy tickets", "A riot", "The Reader", "FRIENDS10", "code=FRIENDS10")
      expect(response.body).not_to include("/e/c/", "/e/o/")
      get manage_follower_email_preview_path(email, follower_id: nameless.id)
      expect(response.body).to include("Hi friend!")
      get manage_follower_email_preview_path(email, dark: 1)
      expect(response.body).to include("background-color: #1c1c1e")
    end

    it "sends a test to up to five addresses, with a note" do
      email = draft
      expect {
        post manage_follower_email_test_path(email), params: { addresses: "a@example.com, b@example.com\nc@example.com", note: "Read the second line" }
      }.to have_enqueued_mail(FollowerMailer, :test_email).exactly(3).times
      perform_enqueued_jobs
      mail = ActionMailer::Base.deliveries.find { |sent| sent.to == [ "a@example.com" ] }
      expect(mail.subject).to eq("[Test] November")
      expect(mail.html_part.body.decoded).to include("Read the second line", "Hi Tim!")
      expect(email.follower_email_deliveries).to be_empty

      post manage_follower_email_test_path(email), params: { addresses: (1..6).map { |n| "p#{n}@example.com" }.join(",") }
      expect(flash[:alert]).to eq("A test goes to 5 addresses at most.")
      post manage_follower_email_test_path(email), params: { addresses: "nope" }
      expect(flash[:alert]).to eq("nope isn't an email address.")
    end

    it "checks it before sending" do
      past = create(:show, production: production, date_and_time: 2.days.ago)
      email = draft([ { "id" => "a1", "type" => "text", "html" => "<div>Hi</div>" }, { "id" => "a2", "type" => "show", "show_id" => past.id },
                      { "id" => "a3", "type" => "button", "label" => "Go", "url" => "" } ], subject: "TICKETS ON SALE NOW!!!")
      get manage_follower_email_check_path(email)
      expect(response.body).to include("The subject is shouting.", "has already happened.", "A button has no link.", "The email is small enough for Gmail to show whole.")
      expect(response.body).to include(%(<turbo-frame id="email-check"))
    end
  end

  describe "who and when" do
    it "counts everyone once, takes out who it is told to, and shows the names" do
      maria = on_list("maria@example.com", "Maria Okafor")
      ben = on_list("ben@example.com", "Ben Ito")
      vips = org.mailing_lists.create!(name: "VIPs")
      on_list("ben@example.com", list: vips)
      on_list("zed@example.com", "Zed Unsubscribed").unsubscribe!
      order = create(:ticket_order, organization: org, ticket_listing: listing, status: "paid", buyer_email: "maria@example.com") rescue nil
      maria.follower_sources.create!(kind: "checkout", production: production, show: show, ticket_order: order, occurred_at: 1.day.ago)

      email = draft([ { "id" => "a1", "type" => "show", "show_id" => show.id } ], targets: { "ready" => [ "everyone" ], "list_ids" => [ vips.id ], "exclude_has_tickets" => true })
      audience = email.audience
      expect(audience.breakdown).to eq([ [ "Everyone", 3 ], [ "VIPs list, not already counted", 0 ] ])
      expect(audience.left_out_rows).to eq([ [ "Already has tickets to a show in this email", 1 ] ])
      expect(audience.recipients.pluck(:email)).to eq([ "ben@example.com" ])

      get manage_edit_follower_email_path(email, review: 1)
      expect(response.body).to include("Send this email?", "Left out: already has tickets to a show in this email", "Send to 1 person", "See the names", "Ben Ito",
                                       "At a set time", "The check")
      expect(response.body).not_to include("Zed Unsubscribed")

      came = draft(targets: { "ready" => [ "came" ] })
      expect(came.audience.recipients.pluck(:email)).to eq([ "maria@example.com" ])
      ben.update!(last_emailed_at: 2.days.ago)
      rested = draft(targets: { "list_ids" => [ main.id ], "exclude_emailed_days" => 7 })
      expect(rested.audience.recipients.pluck(:email)).to eq([ "maria@example.com" ])
    end

    it "schedules it, lists it, cancels it, and sends it when its time comes" do
      on_list("maria@example.com", "Maria Okafor")
      email = draft
      post manage_follower_email_deliver_path(email), params: { when: "later", send_at: 2.days.from_now.strftime("%Y-%m-%dT%H:%M") }
      expect(email.reload).to have_attributes(status: "scheduled", scheduled_by: owner)
      expect(email.follower_email_deliveries).to be_empty
      expect(flash[:notice]).to start_with("Scheduled for ")

      get manage_mailing_lists_path
      expect(Nokogiri::HTML(response.body).at_css("[data-scheduled-emails]").text).to include("November", "Sends ")
      get manage_follower_email_path(email)
      expect(response.body).to include("Scheduled", "Cancel and edit", "Would send to today")
      # A scheduled email can't be changed without cancelling it.
      patch manage_follower_email_path(email, format: :json), params: { follower_email: { subject: "Changed" } }
      expect(response).to have_http_status(:conflict)

      post manage_follower_email_unschedule_path(email)
      expect(email.reload).to have_attributes(status: "draft", scheduled_at: nil)

      post manage_follower_email_deliver_path(email), params: { when: "later", send_at: 1.minute.ago.strftime("%Y-%m-%dT%H:%M") }
      expect(flash[:alert]).to eq("Pick a time that hasn't passed yet.")
      post manage_follower_email_deliver_path(email), params: { when: "later", send_at: 1.hour.from_now.strftime("%Y-%m-%dT%H:%M") }
      on_list("late@example.com", "Late Joiner")
      travel_to(2.hours.from_now) do
        FollowerEmailScheduleJob.perform_now
        expect(email.reload.status).to eq("sending")
        expect(email.follower_email_deliveries.pluck(:email)).to contain_exactly("maria@example.com", "late@example.com")
      end
    end

    it "puts a scheduled email back in drafts, and says why, when it would take more emails than were agreed" do
      on_list("maria@example.com")
      email = draft
      FollowerEmailSender.send!(email, owner, at: 1.hour.from_now)
      allow_any_instance_of(FollowerEmailAllowance).to receive(:blocks_needed).and_return(1)
      travel_to(2.hours.from_now) { FollowerEmailScheduleJob.perform_now }
      expect(email.reload).to have_attributes(status: "draft", scheduled_at: nil)
      expect(email.follower_email_deliveries).to be_empty
    end
  end

  describe "once it is sent" do
    let!(:maria) { on_list("maria@example.com", "Maria Okafor") }
    let!(:ben) { on_list("ben@example.com", "Ben Ito") }
    let(:email) do
      draft([ { "id" => "a1", "type" => "text", "html" => %(<div>Hi {{first_name}}! <a href="https://example.com/news">Read more</a></div>) },
              { "id" => "a2", "type" => "show", "show_id" => show.id } ])
    end

    before do
      FollowerEmailSender.send!(email, owner)
      perform_enqueued_jobs(only: FollowerEmailSendJob)
    end

    def copy_for(follower) = email.follower_email_deliveries.find_by(follower: follower)

    def links_in(mail)
      mail.html_part.body.decoded.scan(%r{href="[^"]*(/e/c/[^"]+)"}).flatten
    end

    it "counts opens and clicks itself, and only ever sends a click on to a link the email carries" do
      mail = ActionMailer::Base.deliveries.find { |sent| sent.to == [ "maria@example.com" ] }
      token = FollowerEmailTracking.token_for(copy_for(maria).id)
      get email_open_path(token: token)
      expect(response.media_type).to eq("image/gif")
      expect(copy_for(maria)).to have_attributes(opens_count: 1)
      expect(copy_for(maria).opened_at).to be_present

      news = email.follower_email_links.find_by(url: "https://example.com/news")
      expect(links_in(mail)).to include("/e/c/#{token}/#{news.id}")
      get email_click_path(token: token, link: news.id)
      expect(response).to redirect_to("https://example.com/news")
      expect(copy_for(maria)).to have_attributes(clicks_count: 1)
      expect(news.reload.clicks_count).to eq(1)

      # A link from another email, a made-up copy, and a changed token go nowhere.
      other_link = draft.follower_email_links.create!(url: "https://evil.example/", position: 0)
      get email_click_path(token: token, link: other_link.id)
      expect(response).to redirect_to(root_url)
      get email_click_path(token: "#{copy_for(maria).id}-0000000000000000", link: news.id)
      expect(response).to redirect_to(root_url)
      expect(news.reload.clicks_count).to eq(1)
      # A click by someone whose mail app never fetched the picture still counts as an open.
      get email_click_path(token: FollowerEmailTracking.token_for(copy_for(ben).id), link: news.id)
      expect(copy_for(ben).opened_at).to be_present
    end

    it "shows what it did: opens, clicks by link, each reader's line, and a download of its own followers" do
      FollowerEmailTracking.opened!(copy_for(maria))
      FollowerEmailTracking.clicked!(copy_for(maria), email.follower_email_links.find_by(url: "https://example.com/news"))
      copy_for(ben).update!(status: "bounced", error: "550 No such mailbox", failed_at: Time.current)
      ben.update!(status: "bounced")

      get manage_follower_email_path(email)
      expect(response).to have_http_status(:ok)
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("[data-opens-approximate]").text).to include("Opens are approximate")
      expect(doc.at_css("[data-links]").text).to include("example.com/news", "1 reader")
      lines = doc.css("[data-recipients] [data-reader]")
      expect(lines.map { |line| [ line.text.squish, line["data-reader"] ] }).to eq([ [ "Ben Ito ben@example.com Bounced", "bounced" ], [ "Maria Okafor maria@example.com Clicked", "clicked" ] ])

      get manage_follower_email_path(email, show: "clicked")
      expect(Nokogiri::HTML(response.body).css("[data-recipients] [data-reader]").size).to eq(1)
      get manage_follower_email_path(email, q: "ben@")
      expect(Nokogiri::HTML(response.body).css("[data-recipients] [data-reader]").text).to include("Ben Ito")

      get manage_follower_email_recipients_path(email, format: :csv)
      expect(response.media_type).to eq("text/csv")
      expect(response.body).to include("Name,Email,What happened", "Maria Okafor,maria@example.com,Clicked", "Ben Ito,ben@example.com,Bounced")

      get manage_follower_emails_compare_path
      expect(response.body).to include("Sent emails", "November", "Opens are approximate")

      get manage_follower_path(ben)
      expect(response.body).to include("Ben Ito", "Email to this address bounced", "550 No such mailbox", "November")
      get manage_follower_path(maria)
      expect(response.body).to include("Emails received", "Clicked")
    end

    it "makes a second send for the people who didn't open it" do
      FollowerEmailTracking.opened!(copy_for(maria))
      get manage_follower_email_path(email.reload)
      expect(response.body).to include("Send it again to the people who didn't open it")
      post manage_follower_email_resend_path(email)
      again = org.follower_emails.order(:id).last
      expect(again).to have_attributes(status: "draft", resend_of_id: email.id, subject: "November")
      expect(again.audience.recipients.pluck(:email)).to eq([ "ben@example.com" ])
      get manage_edit_follower_email_path(again)
      expect(response.body).to include("A second send", "didn't open it")
      # Its audience stays the people who didn't open, whatever is posted.
      patch manage_follower_email_path(again, format: :json), params: { follower_email: { subject: "Did you see this?" }, list_ids: [ main.id ] }
      expect(again.reload.audience.recipients.pluck(:email)).to eq([ "ben@example.com" ])
    end
  end

  it "keeps another organization's emails and followers out of reach" do
    other = create(:organization)
    theirs = other.follower_emails.create!(subject: "Theirs", blocks: [ { "id" => "x", "type" => "heading", "text" => "Hi" } ])
    follower = Follower.for!(other, "x@example.com")
    get manage_edit_follower_email_path(theirs)
    expect(response).to have_http_status(:not_found)
    get manage_follower_path(follower)
    expect(response).to have_http_status(:not_found)
  end
end
