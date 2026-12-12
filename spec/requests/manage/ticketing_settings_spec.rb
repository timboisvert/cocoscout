# frozen_string_literal: true

require "rails_helper"

# Ticketing is a Pro module for an organization's owners and managers (open
# to every Pro organization since 2026-10-06). Its settings hold the box
# office (address, fee switch, opening it) and the v1 tax setup: one name and
# percentage for every ticket.
RSpec.describe "Manage ticketing settings", type: :request do
  let(:password) { "Password123!" }
  let(:superadmin) { create(:user, email_address: "boisvert@gmail.com", password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: superadmin) }

  def sign_in(user)
    create(:organization_role, :manager, user: user, organization: org)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    get manage_path
  end

  describe "who gets in" do
    # The box office lives at /tickets/<name>; /t/ is only the short codes.
    it "shows the box office's address under /tickets, and its short link" do
      sign_in(superadmin)
      get manage_ticketing_settings_path
      expect(response.body).to include("cocoscout.com/tickets/</span>", "The link you share is the short one", "cocoscout.com/t/#{ShortLink.canonical_for!(TicketingProfile.for(org)).code}")
      expect(response.body).not_to include("cocoscout.com/t/</span>")
    end

    it "opens for a superadmin on a Pro org, and says the box office isn't open until they open it" do
      sign_in(superadmin)
      get manage_ticketing_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Your box office isn&#39;t open yet", "Open your box office")
      expect(response.body).to include("/t/#{ShortLink.canonical_for!(TicketingProfile.for(org)).code}")
    end

    it "lets any manager of a Pro organization in, and lets them open the box office themselves" do
      manager = create(:user, password: password)
      sign_in(manager)
      get manage_ticketing_path
      expect(response).to have_http_status(:ok)

      # Selling tickets: the switch itself, and Save.
      get manage_ticketing_settings_section_path(section: "box_office")
      expect(response.body).to include("Selling tickets", "Your box office is closed.", "ticketing_profile[enabled]")
      expect(response.body).not_to include("data-live-dot")
      expect(TicketingProfile.for(org).enabled?).to be(false)
      # A Pro organization's money already pools, box office open or not.
      expect(CocoScoutBalance.pooled?(org)).to be(true)

      # Switching it on and saving opens it; the box then shows it's live.
      patch manage_ticketing_settings_path, params: { ticketing_profile: { enabled: "1" } }
      expect(TicketingProfile.for(org).reload.enabled?).to be(true)
      expect(CocoScoutBalance.pooled?(org)).to be(true)
      get manage_ticketing_settings_section_path(section: "box_office")
      expect(response.body).to include("data-live-dot", "Your box office is open.")

      # Closing it again isn't theirs to do.
      patch manage_ticketing_settings_path, params: { ticketing_profile: { enabled: "0", default_fee_mode: "buyer" } }
      expect(TicketingProfile.for(org).reload.enabled?).to be(true)
    end

    it "keeps a production-team member who isn't a manager out" do
      member = create(:user, password: password)
      create(:organization_role, user: member, organization: org, company_role: "member")
      post handle_signin_path, params: { email_address: member.email_address, password: password }
      get manage_path
      get manage_ticketing_path
      expect(response).to redirect_to(manage_path)
    end

    it "shows the upgrade page on a free org, superadmins included" do
      org.update!(comped_indefinitely: false)
      sign_in(superadmin)
      get manage_ticketing_settings_path
      expect(response).to be_an_open_section_page
    end

    it "puts Ticketing in the Pro nav for managers" do
      sign_in(create(:user, password: password))
      get manage_path
      expect(response.body).to include(manage_ticketing_path)
    end
  end

  describe "box office" do
    before { sign_in(superadmin) }

    it "saves the address, the fee switch and the pilot switch" do
      patch manage_ticketing_settings_path, params: { ticketing_profile: {
        slug: "starsandgarters", default_fee_mode: "org", default_max_per_order: 8,
        support_email: "Box@StarsAndGarters.com", enabled: "1"
      } }
      expect(response).to redirect_to(manage_ticketing_settings_section_path(section: "box_office"))
      profile = org.reload.ticketing_profile
      expect(profile.attributes.slice("slug", "default_fee_mode", "default_max_per_order", "support_email", "enabled"))
        .to eq("slug" => "starsandgarters", "default_fee_mode" => "org", "default_max_per_order" => 8,
               "support_email" => "box@starsandgarters.com", "enabled" => true)
    end

    # Tim, 2026-12-12: which kinds of event go on sale on their own, every
    # event type listed, Shows ticked to start.
    it "chooses which event types sell tickets, and relists the productions that use them" do
      own = create(:production, organization: org, name: "Rising Stars")
      ProductionTicketing.for(own).update!(enabled: true)
      overriding = create(:production, organization: org, name: "Jazz Hands")
      ProductionTicketing.for(overriding).update!(enabled: true, event_matching: "event_types", event_type_filter: [ "show" ])

      get manage_ticketing_settings_section_path(section: "box_office")
      doc = Nokogiri::HTML(response.body)
      card = doc.at_css("#ticketed-event-types")
      expect(card.text).to include("Which dates sell tickets", "Show", "Rehearsal", "Class", "Workshop", "Meeting")
      expect(card.css("input[type=checkbox][checked]").map { |i| i["value"] }).to eq([ "show" ])
      expect(card.css("input[type=checkbox]")).to all(satisfy { |i| i["class"].include?("accent-pink-500") })

      expect {
        patch manage_ticketing_settings_path, params: { ticketing_profile: { ticketed_event_types: [ "", "workshop", "show" ] } }
      }.to have_enqueued_job(ProductionTicketingDatesJob).with(own.production_ticketing.id).exactly(:once)
      expect(response).to redirect_to(manage_ticketing_settings_section_path(section: "box_office"))
      expect(flash[:notice]).to eq("Saved. At every production that sells tickets on CocoScout and uses your box office's event types, shows and workshops go on sale on their own.")
      expect(TicketingProfile.for(org).reload.ticketed_event_types).to eq(%w[show workshop])

      patch manage_ticketing_settings_path, params: { ticketing_profile: { ticketed_event_types: [ "" ] } }
      expect(TicketingProfile.for(org).reload.ticketed_event_types).to eq([])
      expect(flash[:notice]).to start_with("Saved. No kind of event goes on sale on its own now")
    end

    # Cash at the door (Tim, 2026-11-13): the same as any other sale until
    # the box office says cash holds its tax.
    it "saves how cash is taxed, the same as any other sale by default" do
      get manage_ticketing_settings_section_path(section: "tax")
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("[data-cash-tax] input[checked]")["value"]).to eq("same")

      # The fees box saves through the Basic info action and comes back to its own tab.
      patch manage_ticketing_settings_path, params: { from: "tax", ticketing_profile: { cash_tax: "included" } }
      expect(response).to redirect_to(manage_ticketing_settings_section_path(section: "tax"))
      expect(TicketingProfile.for(org).reload.cash_tax).to eq("included")
    end

    it "sets how many days ahead buyers get their reminder, or turns it off" do
      get manage_ticketing_settings_section_path(section: "notifications")
      expect(response.body).to include("Buyer emails", "Reminder email", "1 day before the show", "30 days before the show")

      patch manage_ticketing_settings_path, params: { ticketing_profile: { reminder_days_before: "3" } }
      expect(org.reload.ticketing_profile.reminder_days_before).to eq(3)
      patch manage_ticketing_settings_path, params: { ticketing_profile: { reminder_days_before: "" } }
      expect(org.reload.ticketing_profile.reminder_days_before).to be_nil
      patch manage_ticketing_settings_path, params: { ticketing_profile: { reminder_days_before: "45" } }
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "attaches PDF tickets to the confirmation only once it's turned on" do
      expect(TicketingProfile.for(org).attach_pdf_tickets?).to be(false)
      get manage_ticketing_settings_section_path(section: "notifications")
      expect(response.body).to include("Attach PDF tickets", "ticketing_profile[attach_pdf_tickets]")

      patch manage_ticketing_settings_path, params: { ticketing_profile: { attach_pdf_tickets: "1" } }
      expect(org.reload.ticketing_profile.attach_pdf_tickets?).to be(true)
      patch manage_ticketing_settings_path, params: { ticketing_profile: { attach_pdf_tickets: "0" } }
      expect(org.reload.ticketing_profile.attach_pdf_tickets?).to be(false)
    end

    it "explains the fee switch with a real $20 ticket; the refund policy's fees are a toggle on its own tab" do
      get manage_ticketing_settings_section_path(section: "tax")
      expect(response.body).to include("$21.42").and include("$18.62")
      expect(response.body).not_to include("refunds_after_show", "refund_fees")
      # Saved settings are toggles, never plain checkboxes (Tim, 2026-10-06).
      get manage_ticketing_settings_section_path(section: "refunds")
      expect(response.body).to match(/name="ticketing_profile\[refund_fees\]"[^>]*class="sr-only peer"|class="sr-only peer"[^>]*name="ticketing_profile\[refund_fees\]"/)
    end

    it "keeps an old address working and reserved after the theater changes it" do
      profile = TicketingProfile.for(org)
      profile.update!(enabled: true)
      patch manage_ticketing_settings_path, params: { ticketing_profile: { slug: "starsandgarters" } }
      expect(profile.reload.attributes.slice("slug", "previous_slugs")).to eq("slug" => "starsandgarters", "previous_slugs" => [ "stars-garters" ])

      get "/tickets/stars-garters"
      expect(response).to redirect_to("/tickets/starsandgarters")
      expect(response).to have_http_status(:moved_permanently)

      other = create(:organization, name: "Stars and Garters Too")
      taken = TicketingProfile.new(organization: other, slug: "stars-garters")
      expect(taken).not_to be_valid
      expect(taken.errors[:slug]).to include("is another box office's old address")
      expect(TicketingProfile.for(create(:organization, name: "Stars & Garters")).slug).to eq("stars-garters-2")
    end

    it "refuses an address the /t pages already use" do
      patch manage_ticketing_settings_path, params: { ticketing_profile: { slug: "orders" } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(org.reload.ticketing_profile.slug).to eq("stars-garters")
    end
  end

  describe "tax" do
    before { sign_in(superadmin) }

    def save_tax(percent, name: "Sales tax", mode: "added")
      patch manage_ticketing_settings_tax_path, params: { tax: { name: name, percent: percent, mode: mode } }
    end

    it "sets one percentage for every ticket, and shows what it does to a $20 ticket" do
      save_tax("10.25")
      rule = org.tax_rules.sole
      expect([ rule.money_kind, rule.scope_type, rule.mode, rule.tax_rates.sole.rate_bps ]).to eq([ "tickets", nil, "added", 1_025 ])

      get manage_ticketing_settings_section_path(section: "tax")
      expect(response.body).to include('value="10.25"').and include("$2.05")
    end

    it "takes the tax off when the percentage is cleared" do
      save_tax("10.25")
      save_tax("")
      expect(org.tax_rules).to be_empty
      expect(flash[:notice]).to eq("Tickets now carry no tax.")
    end

    it "retires a rate sales have used instead of changing it" do
      save_tax("10.25")
      old_rate = org.tax_rates.sole
      listing = create(:ticket_listing, organization: org)
      ticket = create(:ticket, ticket_order: create(:ticket_order, ticket_listing: listing))
      TaxLine.create!(organization: org, taxable: ticket, tax_rate: old_rate, name: "Sales tax", rate_bps: 1_025,
                      base_cents: 2_000, tax_cents: 205, sale_date: Date.current)

      save_tax("9", mode: "included")
      expect(old_rate.reload.archived_at).to be_present
      rule = org.tax_rules.sole
      expect([ rule.mode, rule.tax_rates.sole.rate_bps ]).to eq([ "included", 900 ])
    end

    it "explains a number that isn't a percentage" do
      save_tax("ten")
      expect(flash[:alert]).to eq("Enter the tax as a percentage, like 10.25")
      expect(org.tax_rules).to be_empty
    end
  end
  describe "notifications" do
    before { sign_in(superadmin) }

    def page
      get manage_ticketing_settings_section_path(section: "notifications")
      Nokogiri::HTML(response.body)
    end

    it "lists each manager with their plan, and Edit opens their modal with the plans and every email (Tim, 2026-10-20)" do
      doc = page
      expect(response.body).to include("Ticketing emails", "Add an email address")
      expect(response.body).not_to include("check-matrix", "Select all")
      row = doc.at_css("[data-recipient='user:#{superadmin.id}']")
      expect(row.text.squish).to include("The usual · 9 emails", "Edit")
      modal = doc.at_css("#notification-plan-0")
      expect(modal.text.squish).to include("Everything", "The usual", "Just the money", "Pick my own", "Nothing",
                                           "Each online sale", "Each door sale", "Each comp issued", "Each pass redeemed", "Daily summary", "Disputed charge")
      expect(modal.at_css("input[name='plan'][value='usual'][checked]")).to be_present
      expect(modal.css("input[name='kinds[]'][type='checkbox']").size).to eq(TicketingNotifications::KEYS.size)
      expect(modal.at_css("form")["data-controller"]).to eq("notification-plan")
      expect(doc.at_css("#notification-plan-new").text).to include("Add an email address", "Email address")
    end

    it "saves a plan, adds and removes an address, and says what went wrong" do
      fresh = -> { TicketingNotifications.new(Organization.find(org.id)) }
      patch manage_ticketing_settings_notifications_path, params: { recipient: "user:#{superadmin.id}", plan: "everything", kinds: [ "" ] }
      expect(response).to redirect_to(manage_ticketing_settings_section_path(section: "notifications"))
      # A manager's sales as they happen are notifications, not emails (Tim, 2026-11-09).
      expect(flash[:notice]).to include("gets everything: 11 emails and 4 kinds as notifications.")
      expect(fresh.call.emails_for("sale")).to eq([])
      expect(fresh.call.emails_for("daily_summary")).to eq([ superadmin.email_address ])
      expect(page.at_css("[data-recipient='user:#{superadmin.id}']").text.squish).to include("Everything · 11 emails · 4 notifications")

      patch manage_ticketing_settings_notifications_path,
            params: { recipient: "new", email: "box@starsandgarters.com", plan: "custom", kinds: [ "", "sale", "door_sale" ] }
      expect(flash[:notice]).to eq("Saved. box@starsandgarters.com gets their own pick: 2 emails.")
      # An address with no account still gets each sale by email: it's all it can get.
      expect(fresh.call.emails_for("door_sale")).to contain_exactly("box@starsandgarters.com")
      expect(page.at_css("[data-recipient='email:box@starsandgarters.com']").text.squish).to include("Their own pick · 2 emails", "Not a manager here")

      patch manage_ticketing_settings_notifications_path, params: { recipient: "email:box@starsandgarters.com", remove: "1", plan: "custom" }
      expect(flash[:notice]).to eq("box@starsandgarters.com won't get Ticketing email any more.")
      expect(fresh.call.emails_for("sale")).to eq([])

      patch manage_ticketing_settings_notifications_path, params: { recipient: "user:#{superadmin.id}", plan: "nothing" }
      expect(flash[:notice]).to end_with("gets no Ticketing email.")
      expect(TicketingNotifications::KEYS.map { |key| fresh.call.emails_for(key) }).to all(be_empty)

      patch manage_ticketing_settings_notifications_path, params: { recipient: "new", email: "nope", plan: "usual" }
      expect(flash[:alert]).to eq("nope isn't an email address.")
    end
  end
end
