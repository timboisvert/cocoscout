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
      # The organization's own templates first, then the starters it hasn't made its own, then Blank.
      lineup = org.newsletter_templates.sole
      expect(lineup).to have_attributes(name: "Monthly lineup", starter_key: "monthly_lineup")
      expect(doc.css("[data-templates] [data-template]").map { |card| card["data-template"] })
        .to eq([ "template-#{lineup.id}" ] + %w[one_show last_chance just_added plain_letter blank])
      own = doc.at_css("[data-templates] form[data-template='template-#{lineup.id}']")
      expect(own["action"]).to eq(manage_use_newsletter_template_path(lineup))
      expect(own.text.squish).to include("Monthly lineup", "Yours")
      expect(doc.at_css("#template-one_show-form")["action"]).to eq(manage_use_newsletter_starter_path("one_show"))
      expect(doc.at_css("[data-templates] form[data-template='blank']")["action"]).to eq(manage_follower_emails_path)
      # Nothing to suggest, so the row of suggestions isn't there at all.
      expect(doc.at_css("[data-worth-an-email]")).to be_nil
      # "Thank you for coming" needs a date that has happened, and there is none.
      expect(response.body).not_to include("Thank you for coming")
    end

    it "starts an email from one of the organization's own templates, filled in on that day" do
      get manage_follower_email_start_path
      lineup = org.newsletter_templates.sole
      post manage_use_newsletter_template_path(lineup)
      email = org.follower_emails.last
      expect(response).to redirect_to(manage_edit_follower_email_path(email))
      expect(email.subject).to eq("#{Time.current.strftime('%B')} at Stars & Garters")
      expect(email.blocks.map { |block| block["type"] }).to start_with("heading", "text", "shows")
      expect(email.blocks.third).to include("mode" => "pick", "show_ids" => [ show.id ], "layout" => "three")
      # Its marked spot is empty, and the check before sending names it.
      expect(email.blocks.second).to include("spot" => true, "html" => "")
      get manage_follower_email_check_path(email)
      expect(response.body).to include("Write your words in the marked spot.", "Go to Design")
      # It can't be sent until the spot is written in.
      on_list("maria@example.com")
      get manage_edit_follower_email_path(email, review: 1)
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("[data-send-state='unwritten']").text.squish).to include("This email has a marked spot with nothing written in it yet.", "Go to Design")
      expect(doc.at_css("#deliver-form")).to be_nil
      expect { FollowerEmailSender.send!(email, owner) }.to raise_error(FollowerEmailSender::Error, "Write your words in the marked spot first.")
      written = email.blocks.map { |block| block["spot"] ? block.merge("html" => "<div>Here is the month.</div>") : block }
      patch manage_follower_email_path(email), as: :json,
            params: { blocks: written.to_h { |block| [ block["id"], block.except("id") ] }, block_order: written.map { |block| block["id"] } }
      expect(email.reload.blocks.second).to include("spot" => true, "html" => "<div>Here is the month.</div>")
      expect(NewsletterTemplateFill.empty_spot?(email)).to be(false)
      get manage_edit_follower_email_path(email, review: 1)
      expect(Nokogiri::HTML(response.body).at_css("[data-send-state='unwritten']")).to be_nil
      expect(lineup.reload.uses_count).to eq(1)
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
    it "opens on the Design step: the blocks to add, the email itself to write on, and a panel for each kind of block" do
      email = draft([ { "id" => "a1", "type" => "heading", "text" => "Big news" }, { "id" => "a2", "type" => "show", "show_id" => show.id } ])
      get manage_edit_follower_email_path(email)
      expect(response).to have_http_status(:ok)
      doc = Nokogiri::HTML(response.body)
      editor = doc.at_css("[data-controller='email-editor']")
      expect(JSON.parse(editor["data-email-editor-blocks-value"]).map { |block| block.slice("id", "type") })
        .to eq([ { "id" => "a1", "type" => "heading" }, { "id" => "a2", "type" => "show" } ])
      expect(editor["data-email-editor-save-url-value"]).to eq(manage_follower_email_path(email))
      # The three steps, the name, and what the bar offers.
      bar = doc.at_css("[data-editor-bar]")
      expect(bar.at_css("[data-editor-name]").text).to eq("November")
      expect(bar.css("[data-wizard-steps] nav li").map { |step| step.text.squish }).to eq([ "1 Design", "2 Send to", "3 Review and send" ])
      expect(bar.text.squish).to include("Saved", "Preview", "Send a test", "Next: Send to")
      expect(bar.at_css("a[href='#{manage_edit_follower_email_path(email, step: 'to')}']")).to be_present
      # The rail of blocks, the subject and preview line, and the email in a frame the mailer draws.
      expect(doc.css("[data-rail] [data-rail-kind]").map { |button| button["data-rail-kind"] }).to eq(EmailBlocks::NEWSLETTER)
      expect(doc.at_css("[data-rail]").text).to include("Drag one onto the email, or click a pink line on it.")
      # The rail's tiles sit in groups by what a block is for, and the page is the whole window.
      expect(doc.css("[data-rail] [data-rail-group]").map { |group| group.text.squish }).to eq([ "Words", "Pictures and links", "From your box office", "Staying in touch" ])
      expect(doc.css("[data-rail] [data-rail-kind] svg").size).to eq(EmailBlocks::NEWSLETTER.size)
      expect(doc.at_css("[data-editor-bar][data-full-screen-bar] a[href='#{manage_mailing_lists_path}']")["title"]).to eq("Back to Newsletters")
      expect(doc.at_css("[data-nav-panel], nav[aria-label='Main']")).to be_nil
      expect(doc.at_css("input[data-email-editor-target='subject']")["value"]).to eq("November")
      expect(doc.at_css("input[data-email-editor-target='preheader']")).to be_present
      expect(doc.at_css("iframe[data-email-editor-target='frame']")["src"]).to eq(manage_follower_email_canvas_path(email))
      # A panel of settings for every kind, and the show block's own.
      expect(doc.css("template[data-email-editor-target='panel']").map { |template| template["data-kind"] }).to match_array(EmailBlocks::NEWSLETTER)
      panel = Nokogiri::HTML.fragment(doc.at_css("template[data-kind='show']").inner_html)
      expect(panel.at_css("select[data-field='show_id'] option[value='#{show.id}']")["data-production"]).to eq(production.id.to_s)
      expect(panel.css("[data-choice='layout'] [data-value]").map(&:text)).to eq([ "Poster beside", "Poster on top", "No poster" ])
      expect(panel.css("[data-array='parts']").map { |box| box["value"] }).to eq(%w[tagline description price seats])
      expect(panel.css("[data-array='parts']").map { |box| box["class"] }).to all(include("accent-pink-500"))
      expect(panel.text.squish).to include("The button says", "The poster, the words, and the price come from the show. Change the description here and it changes in this email only.")
      # The old composer's form and its menu of followers' names are gone.
      expect(doc.at_css("#follower-email-form")).to be_nil
      expect(response.body).not_to include("Preview as", "As you")
    end

    it "draws the email to write on with the mailer: each block named, fill-ins as typed, and a place for a block with nothing in it yet" do
      email = draft([ { "id" => "a1", "type" => "heading", "text" => "Hello {{first_name|friend}}" },
                      { "id" => "a2", "type" => "text", "html" => "<div>Hi {{first_name}}, <a href=\"https://starsandgarters.example/tickets/x\">tickets</a></div>" },
                      { "id" => "a3", "type" => "show", "show_id" => show.id },
                      { "id" => "a4", "type" => "show" }, { "id" => "a5", "type" => "text", "html" => "" }, { "id" => "a6", "type" => "image" } ])
      get manage_follower_email_canvas_path(email)
      expect(response).to have_http_status(:ok)
      doc = Nokogiri::HTML(response.body)
      wrappers = doc.css("[data-canvas-blocks] > [data-block]")
      expect(wrappers.map { |wrapper| [ wrapper["data-block"], wrapper["data-type"] ] })
        .to eq([ %w[a1 heading], %w[a2 text], %w[a3 show], %w[a4 show], %w[a5 text], %w[a6 image] ])
      expect(wrappers[0].at_css("h2").text).to eq("Hello {{first_name|friend}}")
      # The words are the ones kept, so typing on them never saves a filled-in name or a marked link.
      expect(wrappers[1].at_css(".words").inner_html).to include("Hi {{first_name}}", %(href="https://starsandgarters.example/tickets/x"))
      expect(wrappers[2].text).to include("Laugh-Along, Live!", "Buy tickets")
      expect(wrappers[3].at_css("[data-empty-block]").text.squish).to eq("A show Choose a show.")
      expect(wrappers[4].at_css(".words")).to be_present
      expect(wrappers[5].at_css("[data-empty-block]").text.squish).to eq("Image Choose a picture.")
      # It is the organization's own email: its top and its foot.
      expect(response.body).to include("1 Main St, Chicago, IL 60601", "Unsubscribe")

      # What a reader gets has none of this.
      get manage_follower_email_preview_path(email)
      expect(response.body).not_to include("data-block", "data-canvas-blocks", "data-empty-block", "Choose a show.")
      expect(response.body).to include("Hello Tim")
    end

    it "answers a save with the email drawn again, and leaves who gets it alone" do
      email = draft([ { "id" => "a1", "type" => "heading", "text" => "Old" } ], targets: { "list_ids" => [ main.id ], "ready" => [ "came" ] })
      patch manage_follower_email_path(email), as: :json, params: {
        follower_email: { subject: "December", preheader: "What's on" }, block_order: %w[a1 n1],
        blocks: { "a1" => { type: "heading", text: "New words" }, "n1" => { type: "show", show_id: show.id, layout: "beside", parts: [], button: "Come along" } }
      }
      answer = response.parsed_body
      expect(answer).to include("saved" => true)
      expect(answer["blocks"].map { |block| block.slice("id", "type") }).to eq([ { "id" => "a1", "type" => "heading" }, { "id" => "n1", "type" => "show" } ])
      canvas = Nokogiri::HTML(answer["canvas"])
      expect(canvas.css("[data-block]").map { |wrapper| wrapper["data-block"] }).to eq(%w[a1 n1])
      expect(canvas.at_css("[data-block='a1'] h2").text).to eq("New words")
      expect(canvas.at_css("[data-block='n1']").text).to include("Laugh-Along, Live!", "Come along")
      email.reload
      expect(email).to have_attributes(subject: "December", preheader: "What's on")
      expect(email.blocks.last).to include("layout" => "beside", "parts" => [], "button" => "Come along")
      expect(email.targets).to eq("list_ids" => [ main.id ], "ready" => [ "came" ])

      # An email with nothing left in it.
      patch manage_follower_email_path(email), as: :json, params: { follower_email: { subject: "December" }, blocks: {}, block_order: [] }
      expect(email.reload.blocks).to eq([])
    end

    it "draws a show the way its block is set: the poster's place, what is ticked, the button's words, and its own description" do
      production.update!(tagline: "A sing-along", description: "The whole room sings.")
      listing.ticket_tiers.create!(name: "General admission", price_cents: 2500, quantity: 40)
      production.posters.create!(is_primary: true, image: fixture_file_upload("test_image.png", "image/png"))
      draw = lambda do |fields|
        email = draft([ { "id" => "s1", "type" => "show", "show_id" => show.id }.merge(fields) ])
        get manage_follower_email_preview_path(email)
        Nokogiri::HTML(response.body)
      end

      # A block from before the settings: the poster on top, the tagline, and the description.
      before = draw.({})
      expect(before.text).to include("A sing-along", "The whole room sings.", "Buy tickets")
      expect(before.text).not_to include("seats left", "From $")
      expect(before.at_css("img[width='220']")).to be_present

      beside = draw.("layout" => "beside", "parts" => %w[price seats], "button" => "Come along", "description" => "Written for this email.")
      expect(beside.at_css("img[width='152']")).to be_present
      expect(beside.text).to include("Come along", "40 seats left")
      expect(beside.text).to match(/From \$\d+/)
      expect(beside.text).not_to include("A sing-along", "The whole room sings.", "Written for this email.", "Buy tickets")

      plain = draw.("layout" => "none", "parts" => %w[description], "description" => "Written for this email.")
      expect(plain.css("img[alt='Laugh-Along, Live!']")).to be_empty
      expect(plain.text).to include("Written for this email.")
      expect(plain.text).not_to include("The whole room sings.")

      # Sold out by the time the copy is drawn: the button says so, whatever it was given.
      listing.ticket_tiers.sole.update!(availability: "sold_out")
      gone = draw.("layout" => "beside", "parts" => %w[price seats], "button" => "Come along")
      expect(gone.text).to include("Sold out")
      expect(gone.text).not_to include("Come along", "seats left")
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

    it "opens a preview over any step: a computer and a phone side by side, a Dark mode switch, with a name or without one" do
      email = draft([ { "id" => "a1", "type" => "text", "html" => "<div>Hi {{first_name|friend}}!</div>" } ])
      email.update!(subject: "Back this spring, {{first_name}}", preheader: "For {{first_name|you}} and {{organization_name}}")
      [ nil, "to", "review" ].each do |step|
        get manage_edit_follower_email_path(email, step: step)
        doc = Nokogiri::HTML(response.body)
        window = doc.at_css("#preview-modal [data-controller='email-preview']")
        expect(window["data-email-preview-url-value"]).to eq(manage_follower_email_preview_window_path(email))
        expect(window.css("[data-email-preview-target='choice']").map { |pill| pill.text.strip }).to eq([ "With a name", "Without a name" ])
        # Light or dark is its own switch, off to start.
        switch = window.at_css("[data-preview-switches] [data-preview-dark] input[type='checkbox'][data-email-preview-target='dark']")
        expect(switch["aria-label"]).to eq("Dark mode")
        expect(switch["data-action"]).to eq("change->email-preview#dark")
        expect(switch["checked"]).to be_nil
        expect(window.at_css("[data-preview-dark] label[for='#{switch['id']}']").text).to eq("Dark mode")
        expect(doc.at_css("#preview-modal .bg-gradient-to-r.from-pink-500")).to be_present
        expect(doc.at_css("#preview-modal [data-modal-id='test-modal']").text.strip).to eq("Send a test")
        # No menu of followers' names.
        expect(doc.at_css("#preview-modal select")).to be_nil
        expect(doc.at_css("[data-editor-bar] [data-modal-id='preview-modal']").text.strip).to eq("Preview")
      end

      get manage_follower_email_preview_window_path(email)
      body = Nokogiri::HTML.fragment(response.body)
      expect(body.css("[data-preview-screen]").map { |screen| screen["data-preview-screen"] }).to eq(%w[computer phone])
      # Each screen is named by its icon and its word.
      expect(body.css("[data-preview-screen]").map { |screen| screen.at_css("svg[aria-hidden='true'] + span")&.text }).to eq(%w[Computer Phone])
      expect(body.at_css("[data-inbox-subject]").text).to eq("Back this spring, Tim")
      expect(body.at_css("[data-inbox-preheader]").text).to eq("For Tim and #{org.name}")
      expect(body.css("iframe").map { |frame| frame["src"] }).to all(start_with(manage_follower_email_preview_path(email, name: "with")))
      expect(body.at_css("[data-dark-guess]")).to be_nil

      # Without a name: the subject's stray comma and the word for a missing name are there to see.
      get manage_follower_email_preview_window_path(email, name: "without", dark: 1)
      body = Nokogiri::HTML.fragment(response.body)
      expect(body.at_css("[data-inbox-subject]").text).to eq("Back this spring, there")
      expect(body.at_css("[data-inbox-preheader]").text).to eq("For you and #{org.name}")
      expect(body.at_css("[data-dark-guess]").text).to include("Dark is a close guess.")
      expect(body.css("iframe").map { |frame| frame["src"] }).to all(include("name=without").and(include("dark=1")))
      get manage_follower_email_preview_path(email, name: "without")
      expect(response.body).to include("Hi friend!")
      get manage_follower_email_preview_path(email, name: "with")
      expect(response.body).to include("Hi Tim!")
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
      expect(response.body).to include("The subject is shouting.", "has already happened.", "A button has no link.", "The email is small enough for Gmail to show whole.",
                                       "Your mailing address is at the foot.")
      expect(response.body).to include(%(<turbo-frame id="email-check"))
      # Each row that can be put right has the way to do it beside it.
      doc = Nokogiri::HTML(response.body)
      fixes = doc.css("[data-check-item=look]").map { |row| [ row.at_css("span.font-semibold").text, row.at_css("[data-check-fix]")&.text&.squish ] }
      expect(fixes).to eq([ [ "The subject is shouting.", "Change it" ], [ "Laugh-Along, Live! on #{past.date_and_time.strftime('%A, %B %-d')} has already happened.", "Take it out" ],
                            [ "A button has no link.", "Fix it" ] ])
      expect(doc.at_css("a[data-check-fix=design]")["href"]).to eq(manage_edit_follower_email_path(email))
      expect(doc.at_css("a[data-check-fix=design]")["data-turbo-frame"]).to eq("_top")
      expect(doc.at_css("form[action='#{manage_follower_email_take_out_path(email, block_id: 'a2', show_id: past.id)}'] input[name=_method]")["value"]).to eq("delete")

      delete manage_follower_email_take_out_path(email, block_id: "a2", show_id: past.id)
      expect(response).to redirect_to(manage_edit_follower_email_path(email, step: "review"))
      expect(flash[:notice]).to eq("Laugh-Along, Live! on #{past.date_and_time.strftime('%A, %B %-d')} is out of the email.")
      expect(email.reload.blocks.map { |block| block["id"] }).to eq(%w[a1 a3])

      good = draft
      good.update!(preheader: "A line")
      get manage_follower_email_check_path(good)
      expect(Nokogiri::HTML(response.body).css("[data-check-item]").map { |row| "#{row['data-check-item']}: #{row.text.squish}" })
        .to eq([ "ok: It has a subject and a preview line.", "ok: The email is small enough for Gmail to show whole.", "ok: Your mailing address is at the foot." ])
    end

    it "catches a date that sold out since it was added, and takes it out of the email" do
      other = create(:show, production: production, date_and_time: 9.days.from_now.change(hour: 20))
      TicketListing.create!(show: other, status: "on_sale").ticket_tiers.create!(name: "General admission", price_cents: 2000, quantity: 20)
      tier = listing.ticket_tiers.create!(name: "General admission", price_cents: 2000, quantity: 20)
      email = draft([ { "id" => "a1", "type" => "text", "html" => "<div>Hi</div>" }, { "id" => "a2", "type" => "show", "show_id" => show.id },
                      { "id" => "a3", "type" => "shows", "mode" => "pick", "show_ids" => [ show.id, other.id ] } ])
      day = show.date_and_time.strftime("%A, %B %-d")
      expect(FollowerEmailCheck.new(email, probe_links: false).looks).to be_empty

      tier.update!(availability: "sold_out")
      look = FollowerEmailCheck.new(email.reload, probe_links: false).looks.sole
      expect(look.title).to eq("Laugh-Along, Live! on #{day} sold out since you added it.")
      expect(look.detail).to eq('Its button now reads "Sold out".')
      expect(look.fix.to_a).to eq([ "Take it out", :take_out, "a2", show.id ])

      # A date that was already sold out when it was put in is only said to be sold out.
      known = draft([ { "id" => "b1", "type" => "show", "show_id" => show.id } ])
      expect(known.blocks.sole["sold_out_when_added"]).to be(true)
      patch manage_follower_email_path(known, format: :json), params: { block_order: "b1", blocks: { "b1" => { type: "show", show_id: show.id, words: "Last chance" } } }
      expect(known.reload.blocks.sole).to include("words" => "Last chance", "sold_out_when_added" => true)
      look = FollowerEmailCheck.new(known, probe_links: false).looks.sole
      expect([ look.title, look.detail ]).to eq([ "Laugh-Along, Live! on #{day} is sold out.", 'Its button reads "Sold out".' ])
      # Changing the block to a date still on sale starts it afresh.
      patch manage_follower_email_path(known, format: :json), params: { block_order: "b1", blocks: { "b1" => { type: "show", show_id: other.id } } }
      expect(known.reload.blocks.sole).not_to have_key("sold_out_when_added")

      # Taking it out removes its own block first, then the date from the row of several.
      delete manage_follower_email_take_out_path(email, block_id: "a2", show_id: show.id)
      expect(email.reload.blocks.map { |block| block["id"] }).to eq(%w[a1 a3])
      look = FollowerEmailCheck.new(email, probe_links: false).looks.sole
      expect(look.title).to eq("Laugh-Along, Live! on #{day} is sold out.")
      expect(look.fix.block_id).to eq("a3")
      delete manage_follower_email_take_out_path(email, block_id: "a3", show_id: show.id)
      expect(email.reload.blocks.last).to include("id" => "a3", "show_ids" => [ other.id ])
      expect(FollowerEmailCheck.new(email, probe_links: false).looks).to be_empty
      # A sent email is never changed.
      email.update!(status: "sent", sent_at: Time.current)
      delete manage_follower_email_take_out_path(email, block_id: "a3", show_id: other.id)
      expect(email.reload.blocks.size).to eq(2)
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
      expect(response.body).to include("Before it goes", "Send a test", "When", "Later", "Going out", "Send it to 1 person")
      expect(audience.arithmetic.map { |line| [ line.words, line.count ] })
        .to eq([ [ "Everyone", 3 ], [ "VIPs list", 1 ], [ "In both, counted once", -1 ], [ "Already has tickets to a show in this email", -1 ], [ "Unsubscribed or bounced", -1 ], [ "Will get it", 1 ] ])

      came = draft(targets: { "ready" => [ "came" ] })
      expect(came.audience.recipients.pluck(:email)).to eq([ "maria@example.com" ])
      ben.update!(last_emailed_at: 2.days.ago)
      rested = draft(targets: { "list_ids" => [ main.id ], "exclude_emailed_days" => 7 })
      expect(rested.audience.recipients.pluck(:email)).to eq([ "maria@example.com" ])
    end

    it "chooses who gets it on step 2, with the sum beside it, single people, and what is left out" do
      maria = on_list("maria@example.com", "Maria Okafor")
      ben = on_list("ben@example.com", "Ben Ito")
      cara = on_list("cara@example.com", "Cara Diaz")
      zed = on_list("zed@example.com", "Zed Unsubscribed").tap(&:unsubscribe!)
      vips = org.mailing_lists.create!(name: "VIPs")
      on_list("ben@example.com", list: vips)
      on_list("dee@example.com", "Dee Vip", list: vips)
      buyers = org.segments.create!(name: "Ticket buyers", rule: { "match" => "all", "conditions" => [ { "type" => "bought", "target" => "any" } ] })
      maria.follower_sources.create!(kind: "checkout", production: production, show: show, occurred_at: 1.day.ago)
      email = draft(targets: { "list_ids" => [ main.id ], "ready" => [ "came" ] })

      get manage_edit_follower_email_path(email, step: "to")
      expect(response).to have_http_status(:ok)
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("[data-controller='email-audience']")).to be_present
      expect(doc.at_css("[data-send-to] form")["action"]).to eq(manage_follower_email_audience_path(email))
      # Segments and lists in one list to tick, each with everyone in it, and what is chosen as labels.
      rows = doc.css("[data-to-groups] [data-row]").map { |row| row.css("span:not(:has(span))").map { |part| part.text.squish }.join(" | ") }
      expect(rows).to include("Ticket buyers | Bought tickets to any show | 1", "Stars & Garters | Main list | 4", "VIPs | 2")
      expect(doc.css("[data-to-groups] input[type=checkbox]").map { |box| box["class"] }).to all(include("accent-pink-500"))
      expect(doc.css("[data-email-audience-target='toChips'] [data-chip]").map { |chip| chip.text.squish }).to eq([ "Came to a show · 1", "Stars & Garters list · 4" ])
      expect(doc.at_css("a[href='#{manage_new_segment_path}']").text.squish).to eq("New segment")
      expect(response.body).to include("Someone in more than one is sent it once.", "Also send to these people", "Leave out",
                                       "Anyone who unsubscribed, or whose address bounced, is always left out.", "Is someone getting it?")
      # Today's audience has no cast, crew, and staff to leave out, so that choice is not offered.
      expect(response.body).not_to include("cast, crew, and staff")
      # The sum is the audience's own.
      lines = doc.css("[data-sum-line]").map { |line| line.text.squish }
      expect(lines).to eq([ "Came to a show 1", "Stars & Garters list 4", "In both, counted once −1", "Unsubscribed or bounced −1", "Will get it 3" ])
      expect(doc.at_css("[data-audience-count]").text).to eq("3")
      expect(doc.at_css("[data-audience-credits]").text.squish).to include("This uses 3 of your 500 email credits.", "One credit sends one email to one person.")

      # Every choice saves by itself and answers with the labels and the sum drawn again.
      theirs = Follower.for!(create(:organization), "else@example.com", name: "Someone Else")
      patch manage_follower_email_audience_path(email), params: {
        audience: "1", segment_ids: [ buyers.id ], list_ids: [ vips.id ], follower_ids: [ cara.id, zed.id, theirs.id ],
        exclude_follower_ids: [ ben.id, theirs.id ], exclude_emailed_days: "7"
      }
      answer = response.parsed_body
      expect(answer["saved"]).to be(true)
      # The single people are kept in no promised order.
      expect(email.reload.targets).to match("list_ids" => [ vips.id ], "segment_ids" => [ buyers.id ], "follower_ids" => match_array([ cara.id, zed.id ]),
                                            "exclude_follower_ids" => [ ben.id ], "exclude_emailed_days" => 7)
      sum = Nokogiri::HTML.fragment(answer["summary"])
      expect(sum.css("[data-sum-line]").map { |line| line.text.squish })
        .to eq([ "VIPs list 2", "Ticket buyers 1", "Added by name 2", "Got an email in the last 7 days 0", "Left out by name −1", "Unsubscribed or bounced −1", "Will get it 3" ])
      expect(Nokogiri::HTML.fragment(answer["chips"]["people"]).css("input[name='follower_ids[]']").map { |input| input["value"] }).to eq([ cara.id.to_s, zed.id.to_s ])
      expect(Nokogiri::HTML.fragment(answer["chips"]["out"]).css("input").map { |input| [ input["name"], input["value"] ] })
        .to eq([ [ "exclude_emailed_days", "7" ], [ "exclude_follower_ids[]", ben.id.to_s ] ])
      # The real send goes to exactly the people the sum counts: leaving out wins, and nobody twice.
      expect(email.audience.recipients.pluck(:email).sort).to eq(%w[cara@example.com dee@example.com maria@example.com])
      expect(email.audience.recipient_count).to eq(3)

      # Why one person is in or out, by name.
      get manage_follower_email_why_path(email), params: { q: "ben" }
      expect(response.parsed_body["people"].sole).to include("line" => "Ben Ito is left out, because Ben was left out by name.", "gets" => false)
      get manage_follower_email_why_path(email), params: { q: "zed" }
      expect(response.parsed_body["people"].sole["line"]).to eq("Zed Unsubscribed is left out, because Zed unsubscribed.")
      get manage_follower_email_why_path(email), params: { q: "Dee" }
      expect(response.parsed_body["people"].sole).to include("line" => "Dee Vip will get it, because Dee is on the VIPs list.", "gets" => true)
      get manage_follower_email_why_path(email), params: { q: "cara" }
      expect(response.parsed_body["people"].sole["line"]).to eq("Cara Diaz will get it, because Cara was added by name.")
    end

    it "finds a follower to add by name or by an address the organization can see, and never by a hidden one" do
      on_list("maria@example.com", "Maria Okafor")
      hidden = on_list("secret.person@example.com", "Sam Shared")
      hidden.follower_sources.create!(kind: "shared", occurred_at: 1.day.ago)
      email = draft
      get manage_follower_email_people_path(email), params: { q: "mar" }
      expect(response.parsed_body["people"]).to eq([ { "id" => Follower.find_by(email: "maria@example.com").id, "name" => "Maria Okafor", "email" => "maria@example.com", "note" => nil } ])
      # Found by name, with the address partly hidden; never found by typing the address.
      get manage_follower_email_people_path(email), params: { q: "Sam Sh" }
      found = response.parsed_body["people"].sole
      expect(found["name"]).to eq("Sam Shared")
      expect(found["email"]).not_to eq("secret.person@example.com")
      get manage_follower_email_people_path(email), params: { q: "secret.per" }
      expect(response.parsed_body["people"]).to eq([])
      get manage_follower_email_people_path(email), params: { q: "m" }
      expect(response.parsed_body["people"]).to eq([])
    end

    it "keeps an email saved with the earlier choices going to the same people, and a second send skips the step" do
      maria = on_list("maria@example.com", "Maria Okafor")
      on_list("ben@example.com", "Ben Ito")
      maria.follower_sources.create!(kind: "checkout", production: production, show: show, occurred_at: 1.day.ago)
      email = draft(targets: { "ready" => %w[came new], "bought_production_ids" => [ production.id ], "exclude_quiet" => true })
      expect(email.audience.recipients.pluck(:email).sort).to eq(%w[ben@example.com maria@example.com])
      get manage_edit_follower_email_path(email, step: "to")
      doc = Nokogiri::HTML(response.body)
      expect(doc.css("[data-email-audience-target='toChips'] [data-chip]").map { |chip| chip.text.squish })
        .to eq([ "Came to a show · 1", "New since your last email · 2", "Bought tickets to Laugh-Along, Live! · 1" ])
      expect(doc.css("[data-email-audience-target='outChips'] [data-chip]").map { |chip| chip.text.squish }).to eq([ "Anyone who hasn't opened an email in six months" ])
      # Posting the page back as it stands changes nothing.
      form = doc.at_css("[data-send-to] form")
      fields = form.css("input[type=checkbox][checked], input[type=hidden]").reject { |input| %w[_method authenticity_token].include?(input["name"]) }
      params = fields.each_with_object({}) { |input, all| input["name"].end_with?("[]") ? (all[input["name"].delete_suffix("[]")] ||= []) << input["value"] : all[input["name"]] = input["value"] }
      patch manage_follower_email_audience_path(email), params: params
      expect(email.reload.targets).to eq("ready" => %w[came new], "bought_production_ids" => [ production.id ], "exclude_quiet" => true)

      sent = draft(status: "sent", sent_at: 1.day.ago)
      again = draft(resend_of: sent, targets: {})
      get manage_edit_follower_email_path(again, step: "to")
      expect(Nokogiri::HTML(response.body).at_css("[data-editor-step]")["data-editor-step"]).to eq("review")
      expect(Nokogiri::HTML(response.body).css("[data-wizard-steps] nav li").map { |step| step.text.squish }).to eq([ "Design", "2 Review and send" ])
    end

    it "reviews it on step 3: what is going out, a test, when, and the one button that sends it" do
      on_list("maria@example.com", "Maria Okafor")
      on_list("ben@example.com", "Ben Ito")
      email = draft
      email.update!(subject: "Back this spring, {{first_name}}", preheader: "Four nights")
      get manage_edit_follower_email_path(email, step: "review")
      doc = Nokogiri::HTML(response.body)
      expect(doc.css("section h2").map { |title| title.text.strip }).to eq([ "Before it goes", "Send a test", "When", "Going out" ])
      expect(doc.at_css("[data-before-it-goes] turbo-frame#email-check")["src"]).to eq(manage_follower_email_check_path(email))

      # A test: to me by default, and to other addresses.
      test = doc.at_css("[data-send-a-test]")
      expect(test.text.squish).to include("A test never uses email credits.", "To me", "Send the test")
      expect(test.at_css("input[type=checkbox][name=to_me]")["checked"]).to be_present
      expect(test.at_css("input[type=checkbox][name=to_me]")["class"]).to include("accent-pink-500")
      expect(test.at_css("input[name=addresses]")["placeholder"]).to eq("And to other addresses")

      # When: now, or later on a day at a time. No line about opens until there are emails to go by.
      at = doc.at_css("[data-when]")
      expect(at.css("input[type=radio][name=when]").map { |radio| [ radio["value"], radio["form"], radio["class"].include?("accent-pink-500") ] })
        .to eq([ [ "now", "deliver-form", true ], [ "later", "deliver-form", true ] ])
      zone = ActiveSupport::TimeZone[org.time_zone.presence || "Central Time (US & Canada)"]
      expect(at.at_css("select[name=send_day] option[selected]").text).to eq((zone.now.to_date + 1).strftime("%A, %B %-d"))
      expect(at.at_css("select[name=send_day] option").text).to eq(zone.now.to_date.strftime("%A, %B %-d"))
      expect(at.at_css("select[name=send_time] option[selected]").text).to eq("9:00 AM")
      expect(at.css("select[name=send_time] option").size).to eq(96)
      expect(doc.at_css("[data-opened-most]")).to be_nil

      # Going out.
      out = doc.at_css("[data-going-out]")
      expect(out.css("dl > div").map { |row| row.css("dt, dd").map { |part| part.text.squish }.join(" ") })
        .to eq([ "From Stars & Garters via CocoScout", "Replies to box@starsandgarters.example", "To 2 people Change", "Uses 2 of your 500 email credits" ])
      expect(out.at_css("[data-going-to] a")["href"]).to eq(manage_edit_follower_email_path(email, step: "to"))
      expect(out.at_css("[data-inbox-subject]").text).to eq("Back this spring, Tim")
      expect(out.at_css("[data-modal-id='preview-modal']").text.squish).to eq("Open the preview")
      form = out.at_css("form#deliver-form")
      expect(form["action"]).to eq(manage_follower_email_deliver_path(email))
      expect(form.text.squish).to eq("Send it to 2 people")
      expect(doc.at_css("[data-review]")["data-email-send-now-label-value"]).to eq("Send it to 2 people")
      expect(out.at_css("[data-email-send-target=line]").text).to include("Once an email is sending, it can't be called back.")

      # A day and a time schedule it, in the organization's time zone.
      day = zone.now.to_date + 3
      post manage_follower_email_deliver_path(email), params: { when: "later", send_day: day.iso8601, send_time: "10:15" }
      expect(email.reload).to have_attributes(status: "scheduled", scheduled_at: zone.parse("#{day.iso8601} 10:15"))
      expect(flash[:notice]).to eq("Scheduled for #{day.strftime('%A, %B %-d')} at 10:15 AM.")
      post manage_follower_email_unschedule_path(email)
      post manage_follower_email_deliver_path(email), params: { when: "later", send_day: (zone.now.to_date - 1).iso8601, send_time: "10:15" }
      expect(response).to redirect_to(manage_edit_follower_email_path(email, step: "review"))
      expect(flash[:alert]).to eq("Pick a time that hasn't passed yet.")

      # The test box: to me and others, or only others, or nobody.
      expect { post manage_follower_email_test_path(email), params: { step: "review", to_me: "1", addresses: "a@example.com" } }
        .to have_enqueued_mail(FollowerMailer, :test_email).exactly(2).times
      expect(response).to redirect_to(manage_edit_follower_email_path(email, step: "review"))
      expect(flash[:notice]).to eq("A test is on its way to #{owner.email_address} and a@example.com.")
      expect { post manage_follower_email_test_path(email), params: { step: "review", to_me: "0", addresses: "a@example.com" } }
        .to have_enqueued_mail(FollowerMailer, :test_email).exactly(1).times
      post manage_follower_email_test_path(email), params: { step: "review", to_me: "0", addresses: "" }
      expect(flash[:alert]).to eq("Tick \"To me\", or add an address for the test to go to.")
    end

    it "says on step 3 why an email can't go yet, in place of the button" do
      email = draft([], subject: "")
      get manage_edit_follower_email_path(email, step: "review")
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("[data-send-state=unwritten]").text.squish).to eq("This email has no subject yet. Go to Design")
      expect(doc.at_css("#deliver-form")).to be_nil
      email.update!(subject: "Something", blocks: [ { "id" => "a1", "type" => "text", "html" => "<div>Hi</div>" } ])
      get manage_edit_follower_email_path(email, step: "review")
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("[data-send-state=nobody]").text.squish).to eq("Nobody this email is sent to can be emailed. Choose who gets it")
      expect(doc.at_css("[data-uses]")).to be_nil
      expect(doc.at_css("#deliver-form")).to be_nil
    end

    it "says when the organization's own emails were opened most, once there are a few to go by" do
      expect(FollowerEmailOpenTimes.for(org)).to be_nil
      readers = (1..8).map { |n| on_list("reader#{n}@example.com", "Reader #{n}") }
      zone = ActiveSupport::TimeZone[org.time_zone.presence || "Central Time (US & Canada)"]
      thursday = zone.now.beginning_of_week(:thursday).change(hour: 9, min: 30) - 7.days
      sent = (0..2).map do |week|
        draft(status: "sent", sent_at: thursday - week.weeks - 1.hour, subject: "Week #{week}").tap do |one|
          readers.each_with_index do |reader, index|
            opened = index < 6 ? thursday - week.weeks + index.minutes : thursday - week.weeks + 2.days + 9.hours
            one.follower_email_deliveries.create!(follower: reader, email: reader.email, status: "sent", opened_at: opened)
          end
        end
      end
      found = FollowerEmailOpenTimes.for(org)
      expect(found.words).to eq("Your last 3 emails were opened most on Thursday mornings.")
      expect(found.next_day(Date.new(2026, 12, 7)).to_s).to eq("2026-12-10")
      expect(found.next_day(Date.new(2026, 12, 10)).to_s).to eq("2026-12-17")

      get manage_edit_follower_email_path(draft, step: "review")
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("[data-opened-most]").text).to eq("Your last 3 emails were opened most on Thursday mornings.")
      # Later starts on the next such morning.
      expect(doc.at_css("select[name=send_day] option[selected]").text).to start_with("Thursday, ")
      expect(doc.at_css("select[name=send_time] option[selected]").text).to eq("10:00 AM")

      # Too few opens to go by: nothing is said.
      FollowerEmailDelivery.where(follower_email_id: sent.map(&:id)).where.not(follower_id: readers.first(2).map(&:id)).update_all(opened_at: nil)
      expect(FollowerEmailOpenTimes.for(org)).to be_nil
    end

    it "schedules it, lists it, cancels it, and sends it when its time comes" do
      on_list("maria@example.com", "Maria Okafor")
      email = draft
      post manage_follower_email_deliver_path(email), params: { when: "later", send_at: 2.days.from_now.strftime("%Y-%m-%dT%H:%M") }
      expect(email.reload).to have_attributes(status: "scheduled", scheduled_by: owner)
      expect(email.follower_email_deliveries).to be_empty
      expect(flash[:notice]).to start_with("Scheduled for ")

      get manage_mailing_lists_path
      waiting = Nokogiri::HTML(response.body).at_css("[data-home-not-sent]")
      expect(waiting.text).to include("Not sent yet", "November", "Scheduled for ")
      expect(waiting.at_css("a[data-scheduled-email='#{email.id}']")["href"]).to eq(manage_follower_email_path(email))
      # The Emails list has it under Scheduled, with how many people it would go to today.
      get manage_follower_emails_path(show: "scheduled")
      row = Nokogiri::HTML(response.body).at_css("[data-emails] tr[data-email-row=scheduled]")
      expect(row.text.squish).to include("November", "Scheduled", "Sends ")
      expect(row.css("td")[2].text.squish).to eq("1")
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
      expect(doc.at_css("[data-sent-tiles]").text.squish).to include("Sent to 2 0 delivered, 1 on the way", "Opened 50% about 1 person", "Clicked 50% 1 person", "Tickets sold 0", "Stopped following 0 1 bounced")
      # Where people clicked: the email itself, each link with its count, and the same as a list for a phone.
      drawn = Nokogiri::HTML(doc.at_css("[data-links] [data-click-map] iframe")["srcdoc"])
      news = drawn.at_css("a[href='https://example.com/news']")
      expect(news.text).to eq("Read more")
      expect(news.next_element.text).to eq("1 click")
      expect(news.next_element["data-clicks"]).to eq("1")
      expect(drawn.css("[data-clicks]").map { |badge| badge.text }.uniq).to contain_exactly("1 click", "No clicks")
      expect(doc.at_css("[data-links] [data-link-list]").text.squish).to include("Read more example.com/news 1 click")
      lines = doc.css("[data-recipients] tr[data-reader]")
      today = Time.current.in_time_zone(org.time_zone.presence || "Central Time (US & Canada)").strftime("%B %-d")
      expect(lines.map { |line| [ line.text.squish, line["data-reader"] ] })
        .to eq([ [ "Ben Ito ben@example.com Bounced Never", "bounced" ], [ "Maria Okafor maria@example.com Clicked #{today}", "clicked" ] ])
      expect(doc.at_css("[data-reader-groups]").text.squish).to include("Everyone 2", "Opened 1", "Clicked 1", "Bought 0", "Didn't open 1", "Bounced 1")
      # Nothing sits beside the title; the other things to do are light buttons at the foot.
      foot = doc.at_css("[data-more-with-this-email]")
      expect(foot.css("a").map { |a| [ a.text.squish, a["href"], a["data-turbo-method"] ] })
        .to eq([ [ "Start a new email from this one", manage_follower_emails_path(from_id: email.id), "post" ],
                  [ "Save it as a template", manage_follower_email_template_path(email), "post" ],
                  [ "Compare it with another email", manage_follower_emails_compare_path, nil ] ])

      # A group can be saved as a segment: the builder is opened with the email and what they did.
      get manage_follower_email_path(email, show: "clicked")
      clicked = Nokogiri::HTML(response.body)
      expect(clicked.css("[data-recipients] tr[data-reader]").size).to eq(1)
      expect(clicked.at_css("[data-recipients] a[href='#{manage_new_segment_path(from_email: email.id, did: 'clicked')}']").text.squish).to eq("Make a segment from these people")
      expect(clicked.at_css("[data-recipients]").text).not_to include("Send again to them")
      get manage_follower_email_path(email, show: "bounced")
      expect(Nokogiri::HTML(response.body).at_css("[data-recipients]").text).not_to include("Make a segment from these people")
      get manage_follower_email_path(email, q: "ben@")
      expect(Nokogiri::HTML(response.body).css("[data-recipients] tr[data-reader]").text).to include("Ben Ito")

      get manage_follower_email_recipients_path(email, format: :csv)
      expect(response.media_type).to eq("text/csv")
      expect(response.body).to include("Name,Email,What happened", "Maria Okafor,maria@example.com,Clicked", "Ben Ito,ben@example.com,Bounced")

      get manage_follower_emails_compare_path
      expect(response.body).to include("Compare emails", "November", "Opens are approximate")

      get manage_follower_path(ben)
      expect(response.body).to include("Ben Ito", "Email to this address bounced", "550 No such mailbox", "November")
      get manage_follower_path(maria)
      expect(response.body).to include("Emails received", "Clicked")
    end

    it "makes a second send for the people who didn't open it" do
      FollowerEmailTracking.opened!(copy_for(maria))
      get manage_follower_email_path(email.reload, show: "unopened")
      doc = Nokogiri::HTML(response.body)
      got = doc.at_css("[data-recipients]")
      expect(got.css("tr[data-reader]").map { |line| line.text.squish }).to eq([ "Ben Ito ben@example.com On its way Never" ])
      expect(got.at_css("a[href='#{manage_new_segment_path(from_email: email.id, did: 'not_opened')}']")).to be_present
      expect(got.at_css("form[action='#{manage_follower_email_resend_path(email)}']").text.squish).to eq("Send again to them")
      # The home offers the same, with how many people that is.
      get manage_mailing_lists_path
      expect(Nokogiri::HTML(response.body).at_css("[data-latest-email] form[action='#{manage_follower_email_resend_path(email)}']").text.squish)
        .to eq("Send again to the 1 who didn't open")
      post manage_follower_email_resend_path(email)
      again = org.follower_emails.order(:id).last
      expect(again).to have_attributes(status: "draft", resend_of_id: email.id, subject: "November")
      expect(again.audience.recipients.pluck(:email)).to eq([ "ben@example.com" ])
      get manage_edit_follower_email_path(again)
      expect(CGI.unescapeHTML(response.body)).to include("A second send", "This goes to the people who didn't open")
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
