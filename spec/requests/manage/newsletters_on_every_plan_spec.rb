# frozen_string_literal: true

require "rails_helper"

# Newsletters on every plan (step 3; Tim, 2026-12-06): an organization on the
# Producer plan has the whole section, purchases email credits by card in the Purchase email credits
# window, and sends; the send window says what an email uses and offers the
# pack it needs; three guards keep CocoScout's sending address clean.
RSpec.describe "Newsletters on every plan", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:owner_person) { create(:person, user: owner, name: "Dan Feltey").tap { |person| owner.update!(default_person: person) } }
  let(:details) { { newsletter_reply_to: "dan@danfeltey.example", email_mailing_address: "123 Example Street, Chicago, IL 60601" } }
  let!(:org) { create(:organization, owner: owner, name: "Dan Feltey", **details) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:main) { MailingList.main_for!(org) }
  let(:kept_card) { { stripe_customer_id: "cus_1", email_card_payment_method_id: "pm_card", email_card_brand: "visa", email_card_last4: "4242" } }

  def sign_in(user, organization = org)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    post set_organization_path(id: organization.id) if organization
  end

  def doc = Nokogiri::HTML(response.body)

  def followers!(count, kind: "checkout", prefix: "f", organization: org, list: main)
    now = Time.current
    rows = count.times.map do |i|
      { organization_id: organization.id, email: "#{prefix}#{i}@example.com", status: "subscribed", unsubscribe_token: SecureRandom.hex(12), created_at: now, updated_at: now }
    end
    ids = Follower.insert_all(rows, returning: %w[id]).rows.flatten
    MailingListMembership.insert_all(ids.map { |id| { mailing_list_id: list.id, follower_id: id, created_at: now, updated_at: now } })
    FollowerSource.insert_all(ids.map { |id| { follower_id: id, kind: kind, occurred_at: now, created_at: now, updated_at: now } })
    ids
  end

  def draft!(organization: org, list: main, subject: "New dates for A Random Memory")
    organization.follower_emails.create!(subject: subject, body: "<p>Hello</p>", status: "draft", created_by: owner,
                                         targets: { "list_ids" => [ list.id ], "segment_ids" => [] })
  end

  def paid_intent(packs:, amount:, id: "pi_pack", follower_email: nil)
    Stripe::PaymentIntent.construct_from(
      id: id, status: "succeeded", amount: amount, payment_method: "pm_card", client_secret: "#{id}_secret",
      latest_charge: { id: "ch_#{id}", receipt_url: "https://pay.example/receipts/#{id}", payment_method_details: { card: { brand: "visa", last4: "4242" } } },
      metadata: { type: "email_pack", organization_id: org.id.to_s, packs: packs.to_s, user_id: owner.id.to_s, follower_email_id: follower_email&.id.to_s }
    )
  end

  before { sign_in(owner) }

  describe "the section on the Producer plan" do
    it "says how many email credits it has in one number on the home, and what they cost on the Email credits page" do
      get manage_mailing_lists_path
      expect(response).to have_http_status(:ok)
      box = doc.at_css("[data-home-credits]")
      expect(box.text.squish).to include("Email credits", "250", "Your first 250 email credits are included.", "Purchase more")
      expect(box.at_css("button[data-modal-id='buy-emails-modal']").text.squish).to eq("Purchase more")
      expect(doc.at_css("[data-buy-emails] #buy-emails-modal")["class"]).to include("hidden")
      expect(response.body).not_to include("sent this month", "emails left")
      # "How they work" opens a window with this plan's own terms, and no other plan's.
      expect(box.at_css("button[data-modal-id='email-credits-explainer']").text.squish).to eq("How they work")
      window = doc.at_css("#email-credits-explainer")
      expect(window.text.squish).to include("How email credits work", "You have 250 email credits",
                                            "One email credit sends one email to one person", "A test never uses email credits.",
                                            "Your first 250 email credits are included", "They are yours once. They don't refill, and they never expire.",
                                            "1,000 email credits are $10, paid by card when you purchase them. Email credits you purchase never expire.")
      expect(window.text).not_to include("every month", "Pro", "monthly bill")

      get manage_email_credits_path
      expect(response).to have_http_status(:ok)
      expect(doc.at_css("[data-credit-tiles]").text.squish)
        .to include("Email credits 250 One credit sends one email to one person.", "Included to start 250 of 250 Used first. These were included once.", "Purchased 0 These never expire.")
      buy = doc.at_css("[data-purchase-credits]")
      expect(buy["data-purchase-credits"]).to eq("card")
      expect(buy.text.squish).to include("Purchase email credits", "1,000 email credits for $10",
                                         "Email credits you purchase never expire. A receipt is emailed to you. A purchase can't be refunded once any of its email credits are used.", "Pay $10")
    end

    it "draws Purchase email credits in the page: sizes, a card the first time, and the refund rule said at the moment of purchasing" do
      get manage_email_credits_path
      window = doc.at_css("[data-buy-emails]")
      expect(window["data-buy-emails"]).to eq("new")
      expect(window.css("input[name=packs]").map { |input| [ input["value"], input["data-price"] ] }).to eq([ %w[1 $10], %w[2 $20], %w[5 $50] ])
      expect(window.at_css("[data-email-pack-target=card]")).to be_present
      expect(window.at_css("[data-pack-terms]").text.squish)
        .to eq("Email credits you purchase never expire. A receipt is emailed to you. A purchase can't be refunded once any of its email credits are used.")
      expect(window.text.squish).to include("Purchase email credits", "The card is kept for the next time you purchase. You can remove it in Billing.", "Pay $10")
      # Nothing about Pro, and nothing about what a ticket costs (Tim, 2026-12-07: "Get rid of that line").
      expect(window.at_css("[data-keeps-buying]")).to be_nil
      expect(window.text).not_to include("Pro")
      expect(response.body).not_to include("One ticket to")
    end

    # Tim, 2026-12-07: "make sure they understand like how many they have
    # left. Not just in text, but like show it."
    it "shows what is left as a bar: what the organization has now, and what the purchase adds" do
      get manage_email_credits_path
      meter = doc.at_css("[data-buy-emails] [data-emails-meter]")
      expect(meter.at_css("[data-emails-now]").text).to eq("250")
      expect(meter.at_css("[data-emails-after]").text).to eq("1,250")
      expect(meter.at_css("[data-email-pack-target=haveBar]")["style"]).to include("width: 20.0%")
      expect(meter.at_css("[data-email-pack-target=addBar]")["style"]).to include("width: 80.0%")
      expect(meter.text.squish).to include("You have now 250 email credits", "After you purchase 1,250 email credits", "250 you have now", "1,000 this adds",
                                           "Your first 250 email credits are included.")
      expect(meter.at_css("[data-email-pack-target=mark]")).to be_nil

      # With the first 250 used and part of a pack left, it says what they are made of.
      org.follower_email_blocks.create!(bought_by: owner, paid_by: "card", emails: 1_000, price_cents: 1_000)
      draft!(subject: "Earlier").update!(status: "sent", sent_at: 2.days.ago, recipient_count: 650, paid_emails_used: 400)
      get manage_email_credits_path
      meter = doc.at_css("[data-buy-emails] [data-emails-meter]")
      expect(meter.at_css("[data-emails-now]").text).to eq("600")
      expect(meter.at_css("[data-emails-made-of]").text).to eq("Your first 250 are used, so these are email credits you purchased.")
    end

    it "opened from a send, marks where that email ends and says what is left after it" do
      followers!(400)
      get manage_edit_follower_email_path(draft!, review: 1)
      meter = doc.at_css("[data-buy-emails] [data-emails-meter]")
      expect(meter["data-sending"]).to eq("400")
      expect(meter.at_css("[data-email-pack-target=mark]")["style"]).to include("left: 32.0%")
      expect(meter.text.squish).to include("400 this email uses", "After this email sends, you will have 850 email credits left.")
    end

    it "mentions Pro in the window only once the organization keeps buying" do
      org.follower_email_blocks.create!(bought_by: owner, paid_by: "card", emails: 5_000, price_cents: 5_000)
      get manage_email_credits_path
      expect(doc.at_css("[data-keeps-buying]").text.squish)
        .to eq("You purchase email credits often. On Pro, 500 email credits per month are included, and 1,000 more are $5. See Pro")
    end

    it "lists what is left and each purchase in Newsletters settings, under Email credits" do
      org.follower_email_blocks.create!(bought_by: owner, paid_by: "card", emails: 1_000, price_cents: 1_000)
      get manage_mailing_list_settings_path(section: "emails")
      expect(response).to have_http_status(:ok)
      card = doc.at_css("[data-emails-left]")
      expect(card["data-emails-left"]).to eq("1250")
      expect(card.text.squish).to include("Email credits", "One credit sends one email to one person.", "1,250 email credits", "1,000 email credits are $10. They never expire.",
                                          "1,000 email credits · purchased by Dan Feltey", "$10.00", "250 email credits to start", "Included", "Purchase email credits")
      expect(doc.css("nav a, aside a").map { |a| a.text.squish }).to include("Replies and mailing address", "Email credits")
    end
  end

  describe "buying by card" do
    it "starts a payment for the card typed in the window, and adds the pack when the payment is in" do
      expect(Stripe::Customer).to receive(:create).and_return(Stripe::Customer.construct_from(id: "cus_new"))
      expect(Stripe::PaymentIntent).to receive(:create) do |params|
        expect(params).to include(amount: 2_000, currency: "usd", customer: "cus_new", setup_future_usage: "off_session", receipt_email: owner.email_address)
        expect(params[:metadata]).to include(type: "email_pack", organization_id: org.id, packs: 2)
        paid_intent(packs: 2, amount: 2_000)
      end
      post manage_email_pack_intent_path, params: { packs: 2 }
      expect(response.parsed_body).to eq("client_secret" => "pi_pack_secret", "id" => "pi_pack")
      expect(org.follower_email_blocks).to be_empty

      allow(Stripe::PaymentIntent).to receive(:retrieve).with("pi_pack").and_return(paid_intent(packs: 2, amount: 2_000))
      get manage_email_pack_done_path(payment_intent: "pi_pack")
      expect(response).to redirect_to(manage_mailing_lists_path)
      expect(flash[:notice]).to eq("2,000 email credits added. A receipt is on its way to #{owner.email_address}, and the card is kept for next time.")
      expect(org.follower_email_blocks.sole).to have_attributes(emails: 2_000, price_cents: 2_000, paid_by: "card", bought_by: owner)
      expect(org.reload).to have_attributes(email_card_payment_method_id: "pm_card", email_card_last4: "4242")

      # Loading the return address again adds nothing.
      get manage_email_pack_done_path(payment_intent: "pi_pack")
      expect(org.follower_email_blocks.count).to eq(1)
    end

    it "refuses a payment that belongs to another organization" do
      other = create(:organization)
      theirs = Stripe::PaymentIntent.construct_from(id: "pi_theirs", status: "succeeded", amount: 1_000,
                                                    metadata: { type: "email_pack", organization_id: other.id.to_s, packs: "1" })
      allow(Stripe::PaymentIntent).to receive(:retrieve).with("pi_theirs").and_return(theirs)
      get manage_email_pack_done_path(payment_intent: "pi_theirs")
      expect(flash[:alert]).to eq("That payment isn't Dan Feltey's.")
      expect(FollowerEmailBlock.count).to eq(0)
    end

    it "charges the kept card in one press, lists the pack in Billing with its receipt, and lets the card be removed" do
      org.update!(kept_card)
      get manage_email_credits_path
      window = doc.at_css("[data-buy-emails]")
      expect(window["data-buy-emails"]).to eq("kept")
      # The kept card is named in the page, with both ways to change it.
      kept = doc.at_css("[data-purchase-credits] [data-kept-card]")
      expect(kept.text.squish).to eq("Visa ending 4242 Use another card Remove the card")
      expect(kept.at_css("button[data-action='click->email-pack#useAnother']")).to be_present
      expect(kept.at_css("button[data-modal-id='remove-email-card-modal']").text.squish).to eq("Remove the card")
      expect(doc.at_css("#remove-email-card-modal form[action='#{manage_email_pack_card_path(return_to: 'credits')}']")).to be_present

      expect(Stripe::PaymentIntent).to receive(:create).once.and_return(paid_intent(packs: 1, amount: 1_000))
      post manage_email_packs_path, params: { packs: 1, purchase_token: "tok", return_to: "settings" }
      expect(response).to redirect_to(manage_mailing_list_settings_path(section: "emails"))
      expect(flash[:notice]).to eq("1,000 email credits added, paid with the Visa ending 4242. A receipt is on its way to #{owner.email_address}.")

      get section_manage_organization_path(org, section: "billing")
      box = doc.at_css("[data-newsletter-emails]")
      expect(box.text.squish).to include("Email credits for Newsletters", "Paid by card when purchased. There is nothing to pay per month.",
                                         "1,000 email credits", "$10.00", "Receipt", "Visa ending 4242, kept for the next time you purchase email credits.", "Remove the card")
      expect(box.at_css("a[href='https://pay.example/receipts/pi_pack']")).to be_present

      expect(Stripe::PaymentMethod).to receive(:detach).with("pm_card")
      delete manage_email_pack_card_path(return_to: "billing")
      expect(org.reload.email_card_payment_method_id).to be_nil
      expect(EmailPackPurchase.card(org)).to be_nil
    end

    it "says the card was declined and adds nothing" do
      org.update!(kept_card)
      allow(Stripe::PaymentIntent).to receive(:create).and_raise(Stripe::CardError.new("Your card was declined.", nil))
      post manage_email_packs_path, params: { packs: 1, purchase_token: "tok" }
      expect(flash[:alert]).to eq("The card was declined. Nothing was charged, and no email credits were added.")
      expect(org.follower_email_blocks).to be_empty
    end

    it "is for owners and managers only" do
      member = create(:user, password: password)
      create(:organization_role, user: member, organization: org, company_role: "member")
      delete session_path rescue nil
      sign_in(member)
      expect(Stripe::PaymentIntent).not_to receive(:create)
      post manage_email_packs_path, params: { packs: 1 }
      expect(org.follower_email_blocks).to be_empty
    end
  end

  describe "on Pro" do
    it "explains the month's email credits, the day the next ones arrive, and what more cost" do
      get manage_mailing_lists_path
      window = doc.at_css("#email-credits-explainer")
      expect(window.text.squish).to include("Your plan includes 500 email credits every month",
                                            "They arrive on the first day of each month. The next 500 arrive on #{Date.current.next_month.beginning_of_month.strftime('%B %-d')}.",
                                            "Any of the 500 you don't use are gone at the end of the month. They don't carry over.",
                                            "1,000 email credits are $5. They go on your next monthly bill.",
                                            "used only once the month's 500 run out, and they never expire.")
      expect(window.text).not_to include("Your first 250")
    end

    let!(:org) { create(:organization, :pro, owner: owner, name: "Stars & Garters", **details) }

    it "puts a purchase on the next bill at $5, with no card in the window" do
      get manage_email_credits_path
      expect(doc.at_css("[data-credit-tiles]").text.squish).to include("Included in #{Date.current.strftime('%B')} 500 of 500 Used first. 500 more arrive on #{Date.current.next_month.beginning_of_month.strftime('%B %-d')}.")
      expect(doc.at_css("[data-purchase-credits]")["data-purchase-credits"]).to eq("bill")
      expect(doc.at_css("[data-purchase-credits] [data-kept-card], [data-purchase-credits] [data-email-pack-target=card]")).to be_nil
      window = doc.at_css("[data-buy-emails]")
      expect(window["data-buy-emails"]).to eq("bill")
      expect(window.css("input[name=packs]").map { |input| input["data-price"] }).to eq(%w[$5 $10 $25])
      expect(window.text.squish).to include("This goes on your next monthly bill, and nothing is charged today.", "Add 1,000 email credits",
                                            "Email credits you purchase never expire. A purchase can't be refunded once any of its email credits are used.")
      expect(window.at_css("[data-emails-meter]").text.squish).to include("You have now 500 email credits", "After you purchase 1,500 email credits",
                                                                          "#{Date.current.strftime('%B')}'s 500 email credits are included in your plan.")
      expect(window.at_css("[data-email-pack-target=card]")).to be_nil

      expect(Stripe::PaymentIntent).not_to receive(:create)
      post manage_email_packs_path, params: { packs: 2 }
      expect(flash[:notice]).to eq("2,000 email credits added. $10 goes on your next monthly bill.")
      expect(org.follower_email_blocks.sole).to have_attributes(emails: 2_000, price_cents: 1_000, paid_by: "bill")

      # Billing has no card box for an organization that never paid by card.
      get section_manage_organization_path(org, section: "billing")
      expect(doc.at_css("[data-newsletter-emails]")).to be_nil
    end
  end

  describe "the send window" do
    it "says what the email uses of the included emails" do
      followers!(142)
      get manage_edit_follower_email_path(draft!, review: 1)
      expect(doc.at_css("[data-uses]").text.squish).to eq("Uses 142 of your 250 email credits")
      expect(response.body).to include("Send it to 142 people", "Replies to", "dan@danfeltey.example")
    end

    it "says what the email costs of a pack" do
      org.follower_email_blocks.create!(bought_by: owner, paid_by: "card", emails: 1_000, price_cents: 1_000)
      used_up = draft!(subject: "Earlier")
      used_up.update!(status: "sent", sent_at: 2.days.ago, recipient_count: 250)
      followers!(142)
      get manage_edit_follower_email_path(draft!, review: 1)
      expect(doc.at_css("[data-uses]").text.squish).to eq("Uses 142 of your 1,000 email credits")
    end

    it "with no card kept, opens Buy emails on the packs the send needs" do
      followers!(400)
      get manage_edit_follower_email_path(draft!, review: 1)
      panel = doc.at_css("[data-send-state=needs-more]")
      expect(panel.text.squish).to include("You need 150 more. 1,000 email credits are $10.", "This email uses 400 email credits, and you have 250.",
                                           "They are paid for by card. The 850 this email doesn't use stay yours.",
                                           "they can't be refunded once it sends")
      expect(doc.at_css("[data-uses]")).to be_nil
      expect(doc.at_css("[data-going-out]").text.squish).to include("Purchase email credits")
      expect(doc.at_css("[data-going-out]").text).not_to include("and send it")
      expect(doc.at_css("#deliver-form")).to be_nil
      window = doc.at_css("[data-buy-emails]")
      expect(window["data-buy-emails"]).to eq("new")
      expect(window.at_css("input[name=packs][checked]")["value"]).to eq("1")
      expect(window.at_css("input[name=email_id]")).to be_present
    end

    it "with a kept card, pays and sends in one press" do
      org.update!(kept_card)
      followers!(400)
      email = draft!
      get manage_edit_follower_email_path(email, review: 1)
      expect(doc.at_css("[data-send-state=needs-more]").text.squish).to include("You need 150 more. 1,000 email credits are $10.", "They are paid for with your Visa ending 4242.")
      form = doc.at_css("form#deliver-form[action='#{manage_follower_email_deliver_path(email)}']")
      expect(form.at_css("input[name=buy_blocks]")["value"]).to eq("1")
      expect(form.text.squish).to eq("Pay $10 and send it")
      expect(doc.at_css("[data-review]")["data-email-send-later-extra-value"]).to eq(" Nothing is charged until it sends.")
      token = form.at_css("input[name=purchase_token]")["value"]

      expect(Stripe::PaymentIntent).to receive(:create).once.and_return(paid_intent(packs: 1, amount: 1_000, follower_email: email))
      post manage_follower_email_deliver_path(email), params: { buy_blocks: 1, purchase_token: token }
      expect(response).to redirect_to(manage_follower_email_path(email))
      expect(email.reload).to have_attributes(status: "sending", recipient_count: 400, paid_emails_used: 150)

      email.update!(status: "sent")
      get manage_follower_email_path(email)
      expect(doc.at_css("[data-cost-line]").text.squish).to eq("This email used 400 email credits: 250 included in your plan, and 150 that you purchased for $1.50.")
      get manage_mailing_lists_path
      expect(doc.at_css("[data-latest-email]").text.squish).to include("It used 400 email credits.")
    end

    it "sends nothing to part of a list when the pack isn't agreed to" do
      org.update!(kept_card)
      followers!(400)
      email = draft!
      expect(Stripe::PaymentIntent).not_to receive(:create)
      post manage_follower_email_deliver_path(email)
      expect(email.reload).to be_draft
      expect(flash[:alert]).to include("This email would use 400 email credits, and you have 250 email credits. Purchase 1,000 more for $10")
    end
  end

  describe "the guards" do
    let(:superadmin_user) { create(:user, email_address: User::SUPERADMIN_EMAILS.first, password: password) }

    it "holds a first send to more than 200 people added by hand, until a superadmin lets it send" do
      superadmin_user
      org.update!(kept_card)
      followers!(210, kind: "paste")
      followers!(60, kind: "checkout", prefix: "c")
      email = draft!(subject: "Spring season on sale")
      get manage_edit_follower_email_path(email, review: 1)
      expect(doc.at_css("[data-send-state=waits]").text.squish)
        .to include("CocoScout looks at this email before it sends.", "It is your first to more than 200 people you added by hand.",
                    "no email credits are used, and nothing is charged, until it sends")

      # Pressing send charges nothing and uses nothing: it waits.
      expect(Stripe::PaymentIntent).not_to receive(:create)
      expect { post manage_follower_email_deliver_path(email), params: { buy_blocks: 1, purchase_token: "tok" } }
        .to change { superadmin_user.notifications.where(kind: "newsletter_waiting").count }.by(1)
      expect(response).to redirect_to(manage_edit_follower_email_path(email))
      expect(email.reload).to have_attributes(status: "draft", held_by: owner, held_buy_blocks: 1)
      expect(email.held_at).to be_present
      expect(email.follower_email_deliveries).to be_empty
      expect(superadmin_user.notifications.last.title).to eq("Dan Feltey's first email to 270 people is waiting for a look")

      get manage_edit_follower_email_path(email)
      expect(doc.at_css("[data-alert-panel]").text.squish).to include("This email is waiting for CocoScout to look at it.", "Take it back to edit")
      expect(response.body).not_to include("Review and send")
      patch manage_follower_email_path(email), params: { follower_email: { subject: "Changed" } }
      expect(email.reload.subject).to eq("Spring season on sale")
      get manage_mailing_lists_path
      expect(response.body).to include("Waiting for a look")

      # The superadmin's page.
      delete session_path rescue nil
      sign_in(superadmin_user, nil)
      get newsletters_waiting_path
      expect(response).to have_http_status(:ok)
      row = doc.at_css("[data-waiting-email='#{email.id}']")
      expect(row.text.squish).to include("Dan Feltey", "Spring season on sale", "270 people, 210 added by hand", "Producer", "no emails sent before",
                                         "Send it back", "Let it send")

      RSpec::Mocks.space.proxy_for(Stripe::PaymentIntent).reset
      expect(Stripe::PaymentIntent).to receive(:create).once.and_return(paid_intent(packs: 1, amount: 1_000, follower_email: email))
      post newsletter_let_send_path(email)
      expect(email.reload).to have_attributes(status: "sending", recipient_count: 270, cleared_by: superadmin_user, held_at: nil)
      expect(owner.notifications.where(kind: "newsletter_let_through_sent").sole.title)
        .to eq("CocoScout looked at “Spring season on sale”, and it is sending to 270 people.")

      # The organization's later emails don't wait.
      expect(NewsletterGuards.waits?(draft!(subject: "Next"))).to be(false)
    end

    # Tim, 2026-12-07: "how do I know that it's happened? How do I know to
    # go look?" The first notice, a count on Superadmin's card, and a
    # reminder each morning while it still waits.
    it "counts what waits on Superadmin's Newsletters card, and reminds the superadmins each morning until it is handled" do
      superadmin_user
      followers!(210, kind: "paste")
      email = draft!(subject: "Spring season on sale")

      travel_to Time.zone.local(2026, 12, 7, 15, 0) do
        post manage_follower_email_deliver_path(email)
        expect(email.reload.held_at).to be_present
        # The same day: the first notice is enough.
        expect { NewsletterWaitingReminderJob.perform_now }.not_to change { superadmin_user.notifications.count }
      end

      travel_to Time.zone.local(2026, 12, 8, 14, 0) do
        expect { NewsletterWaitingReminderJob.perform_now }.to change { superadmin_user.notifications.where(kind: "newsletter_still_waiting").count }.by(1)
        reminder = superadmin_user.notifications.where(kind: "newsletter_still_waiting").last
        expect(reminder.title).to eq("Dan Feltey's email to 210 people is still waiting for a look")
        expect(reminder.path).to eq(newsletters_waiting_path)
        # Once a morning, however many times the job runs.
        expect { NewsletterWaitingReminderJob.perform_now }.not_to change { superadmin_user.notifications.count }

        delete session_path rescue nil
        sign_in(superadmin_user, nil)
        get superadmin_path
        card = doc.at_css("a[href='#{newsletters_waiting_path}']")
        expect(card.at_css("[data-tool-card-count]").text).to eq("1")
        expect(card.text.squish).to include("Newsletters", "1 waiting for a look")
      end

      # A second one waiting: one notice for both.
      other = create(:organization, name: "Thea Presents", **details)
      other_list = MailingList.main_for!(other)
      followers!(205, kind: "manual", prefix: "t", organization: other, list: other_list)
      second = draft!(organization: other, list: other_list, subject: "Hello")
      travel_to(Time.zone.local(2026, 12, 8, 16, 0)) { NewsletterGuards.hold!(second, owner) }
      travel_to Time.zone.local(2026, 12, 9, 14, 0) do
        expect { NewsletterWaitingReminderJob.perform_now }.to change { superadmin_user.notifications.where(kind: "newsletter_still_waiting").count }.by(1)
        expect(superadmin_user.notifications.where(kind: "newsletter_still_waiting").last.title).to eq("2 newsletters are still waiting for a look")
      end

      # Handled: nothing more, and the card is plain again.
      NewsletterGuards.send_back!(email.reload, by: superadmin_user, note: "Where did this list come from?")
      NewsletterGuards.take_back!(second.reload)
      travel_to Time.zone.local(2026, 12, 10, 14, 0) do
        expect { NewsletterWaitingReminderJob.perform_now }.not_to change { superadmin_user.notifications.count }
        get superadmin_path
        card = doc.at_css("a[href='#{newsletters_waiting_path}']")
        expect(card.at_css("[data-tool-card-count]")).to be_nil
        expect(card.text.squish).to include("Waiting for a look, paused")
      end
    end

    it "sends a waiting email back with a note, and it can be taken back to edit" do
      followers!(210, kind: "manual")
      email = draft!
      post manage_follower_email_deliver_path(email)
      expect(NewsletterGuards.waiting?(email.reload)).to be(true)

      post manage_follower_email_take_back_path(email)
      expect(email.reload.held_at).to be_nil
      post manage_follower_email_deliver_path(email)
      expect(NewsletterGuards.waiting?(email.reload)).to be(true)

      delete session_path rescue nil
      sign_in(superadmin_user, nil)
      post newsletter_send_back_path(email), params: { note: "Where did these addresses come from?" }
      expect(email.reload).to have_attributes(status: "draft", held_at: nil, sent_back_note: "Where did these addresses come from?")
      expect(owner.notifications.where(kind: "newsletter_sent_back").sole.title).to eq("CocoScout sent “New dates for A Random Memory” back to your drafts.")

      delete session_path rescue nil
      sign_in(owner)
      get manage_edit_follower_email_path(email)
      expect(doc.at_css("[data-alert-panel]").text.squish)
        .to include("CocoScout sent this email back to your drafts.", "Where did these addresses come from? Nothing was sent, and no email credits were used.")
      expect(response.body).to include("Review and send")
    end

    it "never holds an organization whose followers all chose to follow" do
      followers!(240, kind: "checkout")
      email = draft!
      get manage_edit_follower_email_path(email, review: 1)
      expect(doc.at_css("[data-send-state=waits]")).to be_nil
      post manage_follower_email_deliver_path(email)
      expect(email.reload.status).to eq("sending")
    end

    it "pauses sending when a send's bounces pass 5 in 100, and a superadmin switches it back on" do
      superadmin_user
      ids = followers!(120)
      email = draft!
      FollowerEmailSender.send!(email, owner)
      deliveries = email.follower_email_deliveries.order(:id).to_a
      deliveries.first(6).each { |delivery| delivery.update!(status: "bounced") }
      expect(NewsletterGuards.check_rates!(email)).to be(false)
      deliveries[6].update!(status: "bounced")
      expect { NewsletterGuards.check_rates!(email) }.to change { superadmin_user.notifications.where(kind: "newsletters_paused").count }.by(1)
      expect(org.reload.newsletters_paused_at).to be_present
      expect(org.newsletters_paused_reason).to start_with("7 of the 120 addresses in your last email bounced. That is more than 5 in 100")
      expect(owner.notifications.where(kind: "newsletter_sending_paused").sole.title).to eq("Sending is paused for Dan Feltey.")
      expect(ids.size).to eq(120)

      # Nothing sends while it is paused, and the window says why.
      followers!(3, prefix: "n")
      later = draft!(subject: "Later")
      get manage_edit_follower_email_path(later, review: 1)
      expect(doc.at_css("[data-send-state=paused]").text.squish).to include("Sending is paused for Dan Feltey.", "7 of the 120 addresses")
      expect(doc.at_css("[data-going-out]").text).not_to include("Send it to")
      expect(doc.at_css("#deliver-form")).to be_nil
      post manage_follower_email_deliver_path(later)
      expect(later.reload).to be_draft

      delete session_path rescue nil
      sign_in(superadmin_user, nil)
      get newsletters_waiting_path
      expect(doc.at_css("[data-paused-organization='#{org.id}']").text.squish).to include("Dan Feltey", "7 of the 120 addresses in its last email bounced", "Switch sending back on")
      post newsletter_resume_path(organization_id: org.id)
      expect(org.reload.newsletters_paused_at).to be_nil
      expect(owner.notifications.where(kind: "newsletter_sending_resumed").sole.title).to eq("Dan Feltey can send newsletters again.")
    end

    it "pauses on spam reports past 3 in 1,000, and never counts a send that reached fewer than 100 people" do
      followers!(40)
      small = draft!(subject: "Small")
      FollowerEmailSender.send!(small, owner)
      small.follower_email_deliveries.update_all(status: "bounced")
      expect(NewsletterGuards.check_rates!(small)).to be(false)

      followers!(200, prefix: "g")
      big = draft!(subject: "Big")
      FollowerEmailSender.send!(big, owner, buy_blocks: 0) rescue nil
      org.follower_email_blocks.create!(bought_by: owner, paid_by: "card", emails: 1_000, price_cents: 1_000)
      FollowerEmailSender.send!(big.reload, owner) if big.draft?
      big.follower_email_deliveries.limit(1).update_all(status: "complained")
      expect(NewsletterGuards.check_rates!(big.reload)).to be(true)
      expect(org.reload.newsletters_paused_reason).to start_with("1 of the 240 people your last email went to marked it as spam.")
    end

    it "keeps the superadmin page from everyone else" do
      get newsletters_waiting_path
      expect(response).not_to have_http_status(:ok)
    end
  end

  describe "a pack given back" do
    let(:superadmin_user) { create(:user, email_address: User::SUPERADMIN_EMAILS.first, password: password) }

    it "is offered to superadmins on the Email page while none of it is used" do
      block = EmailPackPurchase.settle!(paid_intent(packs: 1, amount: 1_000))
      delete session_path rescue nil
      sign_in(superadmin_user, nil)
      get finances_email_path
      expect(response.body).to include("Email credits purchased", "By card", "Give back", "Give this purchase back?")

      expect(Stripe::Refund).to receive(:create).and_return(Stripe::Refund.construct_from(id: "re_1"))
      post finances_email_pack_give_back_path(block)
      expect(block.reload).to be_refunded
      get finances_email_path
      expect(response.body).to include("Given back")
    end
  end

  describe "a date sold by another organization" do
    let(:seller) { create(:organization, :pro, name: "Stars & Garters") }
    let!(:seller_profile) { TicketingProfile.for(seller).tap { |profile| profile.update!(enabled: true, slug: "starsandgarters") } }
    let(:seller_show) { create(:show, production: create(:production, organization: seller, name: "A Random Memory"), date_and_time: 9.days.from_now.change(hour: 21)) }
    let!(:listing) { TicketListing.create!(show: seller_show, status: "on_sale").tap { |one| one.ticket_tiers.create!(name: "General", price_cents: 2_000) } }
    let(:mine) { create(:show, production: create(:production, organization: org, name: "A Random Memory"), date_and_time: seller_show.date_and_time, linked_show: seller_show) }

    it "has a Buy tickets button to the seller's page, marked as coming from the email, and counts its sales" do
      follower = Follower.for!(org, "jordan@example.com", name: "Jordan Avery").tap { |one| main.mailing_list_memberships.create!(follower: one) }
      follower.follower_sources.create!(kind: "checkout", occurred_at: 1.day.ago)
      email = draft!
      email.update!(show_ids: [ mine.id ])

      get manage_follower_email_preview_path(email)
      expect(response.body).to include("Tickets from Stars &amp; Garters", "Buy tickets", "/tickets/starsandgarters/#{listing.slug}?", "utm_campaign=fe-#{email.id}")

      FollowerEmailSender.send!(email, owner)
      email.update!(status: "sent")
      order = create(:ticket_order, ticket_listing: listing, status: "paid", paid_at: 1.hour.ago, total_cents: 4_000, utm: { "campaign" => "fe-#{email.id}" })
      2.times { create(:ticket, ticket_order: order, ticket_tier: listing.ticket_tiers.first) }
      # The same campaign on some other organization's sale counts nothing.
      stranger = create(:organization, :pro)
      strange_listing = TicketListing.create!(show: create(:show, production: create(:production, organization: stranger)), status: "on_sale")
      create(:ticket_order, ticket_listing: strange_listing, status: "paid", paid_at: 1.hour.ago, total_cents: 9_900, utm: { "campaign" => "fe-#{email.id}" })

      expect(FollowerEmailSales.for(org, [ email ])).to eq(email.id => { tickets: 2, cents: 4_000 })
      get manage_follower_email_path(email)
      expect(doc.at_css("[data-cost-line]").text.squish).to eq("This email used 1 email credit, included in your plan.")
      expect(doc.at_css("[data-sent-tiles]").text.squish).to include("Tickets sold 2 $40 · 1 buyer")
      expect(response.body).to include("sold by Stars &amp; Garters")
      expect(doc.at_css("[data-sold-elsewhere]")).to be_nil
    end

    it "links a date sold on another site with Get tickets, and says its sales aren't counted" do
      listing.update!(status: "draft")
      seller_show.update!(tickets_mode: "elsewhere", tickets_url: "https://www.eventbrite.com/e/123")
      email = draft!
      email.update!(show_ids: [ mine.id ])
      get manage_follower_email_preview_path(email)
      expect(response.body).to include("Get tickets", "https://www.eventbrite.com/e/123")
      expect(response.body).not_to include("Buy tickets")

      Follower.for!(org, "jordan@example.com").tap { |one| main.mailing_list_memberships.create!(follower: one) }
      FollowerEmailSender.send!(email, owner)
      email.update!(status: "sent")
      get manage_follower_email_path(email)
      expect(doc.at_css("[data-sold-elsewhere]").text.squish).to eq("Tickets for a date in this email are sold somewhere else, so its sales aren't counted here.")
    end
  end
end
