# frozen_string_literal: true

require "rails_helper"

# Emails for Newsletters (step 3; Tim, 2026-12-06): the section is on every
# plan, and the plan changes only the price. Pro includes 500 per month and
# sells 1,000 more for $5 on its monthly bill. The Producer plan includes
# its first 250, once, and sells 1,000 for $10 by card. What a pack paid for
# never expires and stays the organization's on any plan.
RSpec.describe "Emails for Newsletters" do
  include ActiveJob::TestHelper

  let!(:owner) { create(:user) }
  let(:details) { { newsletter_reply_to: "hello@example.com", email_mailing_address: "1 Main St, Chicago, IL 60601" } }
  let!(:organization) { create(:organization, :pro, owner: owner, name: "The Holly Problem", **details) }
  let(:list) { MailingList.main_for!(organization) }
  let(:allowance) { FollowerEmailAllowance.new(organization) }

  # People who chose to follow at a checkout, so no send waits for a look.
  def followers!(count, prefix: "f", kind: "checkout")
    now = Time.current
    rows = count.times.map do |i|
      { organization_id: organization.id, email: "#{prefix}#{i}@example.com", status: "subscribed", unsubscribe_token: SecureRandom.hex(12),
        created_at: now, updated_at: now }
    end
    ids = Follower.insert_all(rows, returning: %w[id]).rows.flatten
    MailingListMembership.insert_all(ids.map { |id| { mailing_list_id: list.id, follower_id: id, created_at: now, updated_at: now } })
    FollowerSource.insert_all(ids.map { |id| { follower_id: id, kind: kind, occurred_at: now, created_at: now, updated_at: now } })
    ids
  end

  def email!
    organization.follower_emails.create!(subject: "News", body: "<p>Hello</p>", status: "draft",
                                         targets: { "list_ids" => [ list.id ], "segment_ids" => [] }, created_by: owner)
  end

  # Marks an email's deliveries as sent, as the send job does.
  def delivered!(follower_email)
    follower_email.follower_email_deliveries.update_all(sent_at: Time.current, status: "sent")
  end

  # A card payment that went through, as the payment processor reports it.
  def paid_intent(packs:, amount:, id: "pi_pack", follower_email: nil)
    Stripe::PaymentIntent.construct_from(
      id: id, status: "succeeded", amount: amount, payment_method: "pm_card",
      latest_charge: { id: "ch_#{id}", receipt_url: "https://pay.example/receipts/#{id}", payment_method_details: { card: { brand: "visa", last4: "4242" } } },
      metadata: { type: "email_pack", organization_id: organization.id.to_s, packs: packs.to_s, user_id: owner.id.to_s, follower_email_id: follower_email&.id.to_s }
    )
  end

  describe "on Pro" do
    it "sends within the month's 500 without buying anything" do
      followers!(120)
      sent = FollowerEmailSender.send!(email!, owner)

      expect(sent.reload).to have_attributes(recipient_count: 120, paid_emails_used: 0)
      expect(organization.follower_email_blocks).to be_empty
    end

    it "stops a send that needs more, saying what a pack costs, and never buys one nobody agreed to" do
      followers!(1_240)
      draft = email!

      expect(allowance.blocks_needed(1_240)).to eq(1)
      expect { FollowerEmailSender.send!(draft, owner) }.to raise_error(FollowerEmailSender::Error, /Add 1,000 more for \$5/)
      expect { FollowerEmailSender.send!(draft, owner, buy_blocks: 2) }.to raise_error(FollowerEmailSender::Error)
      expect(organization.follower_email_blocks).to be_empty
    end

    it "puts the pack on the bill at $5, uses the month's 500 first, and carries what's left over" do
      followers!(1_240)
      expect(Stripe::PaymentIntent).not_to receive(:create)
      sent = FollowerEmailSender.send!(email!, owner, buy_blocks: 1)
      delivered!(sent)

      expect(sent.reload.paid_emails_used).to eq(740)
      block = organization.follower_email_blocks.sole
      expect(block).to have_attributes(emails: 1_000, price_cents: 500, paid_by: "bill", bought_by: owner, follower_email: sent)
      expect(EmailCost.for_email(sent)).to eq(370)

      now = FollowerEmailAllowance.new(organization)
      expect(now).to have_attributes(used: 500, free_left: 0, paid_left: 260, left: 260)
      expect(now.left_words).to eq("0 left this month and 260 more that you've paid for")

      # Next month the 500 come back, and the 260 paid for are still there.
      travel_to(1.month.from_now.beginning_of_month + 2.days) do
        later = FollowerEmailAllowance.new(organization)
        expect(later).to have_attributes(used: 0, free_left: 500, paid_left: 260, left: 760)
        expect(later.paid_part(600)).to eq(100)
        expect(later.cost_cents(600)).to eq(50)
      end
    end

    it "puts each pack on the bill for the month it was bought, and never one that was given back" do
      month = Date.current.beginning_of_month
      organization.follower_email_blocks.create!(bought_by: owner)
      two = EmailPackPurchase.add_to_bill!(organization, packs: 2, by: owner)
      expect(two).to have_attributes(emails: 2_000, price_cents: 1_000, paid_by: "bill")

      expect(UsageRules.follower_email_blocks_cents(organization, month)).to eq(1_500)
      expect(UsageRules.follower_email_blocks_cents(organization, month.next_month)).to eq(0)
      expect(UsageRules.fees_cents(organization, month)).to be >= 1_500
      expect(UsageMonth.new(organization, month).follower_email_blocks_cents).to eq(1_500)

      EmailPackPurchase.give_back!(two, by: owner)
      expect(two.reload).to be_refunded
      expect(UsageRules.follower_email_blocks_cents(organization, month)).to eq(500)
      expect(FollowerEmailAllowance.new(organization).paid_left).to eq(1_000)
    end

    it "keeps what was paid for when the organization leaves Pro, and the next pack is $10 by card" do
      organization.follower_email_blocks.create!(bought_by: owner)
      expect(FollowerEmailAllowance.new(organization).paid_left).to eq(1_000)

      organization.update!(comped_indefinitely: false)
      after = FollowerEmailAllowance.new(organization.reload)
      expect(after).to have_attributes(paid_left: 1_000, free_left: 250, left: 1_250, price_cents: 1_000)
      expect(after.by_card?).to be(true)
    end

    it "pays by card at the Pro price while one of its monthly bills is unpaid" do
      expect(allowance.by_card?).to be(false)
      BillingInvoice.create!(organization: organization, stripe_invoice_id: "in_fail", kind: "usage", status: "open", amount_due_cents: 500,
                             amount_remaining_cents: 500, failed_at: 1.day.ago)
      again = FollowerEmailAllowance.new(organization.reload)
      expect(again.by_card?).to be(true)
      expect(again.price_cents).to eq(500)
      expect { EmailPackPurchase.add_to_bill!(organization, packs: 1, by: owner) }.to raise_error(EmailPackPurchase::Error)
    end
  end

  describe "on the Producer plan" do
    let!(:organization) { create(:organization, owner: owner, name: "Dan Feltey", **details) }

    it "includes the first 250 emails, once" do
      expect(allowance).to have_attributes(included: 250, free_left: 250, left: 250, price_cents: 1_000)
      expect(allowance.left_words).to eq("250 emails left")
      expect(allowance.by_card?).to be(true)

      followers!(142)
      sent = FollowerEmailSender.send!(email!, owner)
      delivered!(sent)
      expect(sent.reload.paid_emails_used).to eq(0)
      expect(EmailCost.for_email(sent)).to eq(0)

      now = FollowerEmailAllowance.new(organization)
      expect(now).to have_attributes(used: 142, free_left: 108, left: 108)
      # They don't come back with a new month.
      travel_to(1.month.from_now.beginning_of_month + 2.days) do
        expect(FollowerEmailAllowance.new(organization)).to have_attributes(free_left: 108, left: 108)
      end
    end

    it "charges the kept card for the pack a send needs, then sends, and says what the email cost" do
      organization.update!(stripe_customer_id: "cus_1", email_card_payment_method_id: "pm_card", email_card_brand: "visa", email_card_last4: "4242")
      followers!(400)
      draft = email!
      expect(allowance.blocks_needed(400)).to eq(1)
      expect(Stripe::PaymentIntent).to receive(:create).once do |params, options|
        expect(params).to include(amount: 1_000, customer: "cus_1", payment_method: "pm_card", confirm: true, off_session: true)
        expect(options[:idempotency_key]).to eq("email-pack-#{organization.id}-abc")
        paid_intent(packs: 1, amount: 1_000, follower_email: draft)
      end

      sent = FollowerEmailSender.send!(draft, owner, buy_blocks: 1, purchase_token: "abc")
      delivered!(sent)

      block = organization.follower_email_blocks.sole
      expect(block).to have_attributes(emails: 1_000, price_cents: 1_000, paid_by: "card", stripe_payment_intent_id: "pi_pack",
                                       receipt_url: "https://pay.example/receipts/pi_pack", bought_by: owner, follower_email: sent)
      expect(sent.reload).to have_attributes(status: "sending", recipient_count: 400, paid_emails_used: 150)
      expect(EmailCost.for_email(sent)).to eq(150)
      expect(FollowerEmailAllowance.new(organization)).to have_attributes(free_left: 0, paid_left: 850, left: 850)
      # CocoScout's own books count the sale the day the card paid.
      expect(CocoScoutLedgerEntry.where(entry_type: "newsletter_emails").sum(:amount_cents)).to eq(1_000)
    end

    it "sends nothing when the card is declined" do
      organization.update!(stripe_customer_id: "cus_1", email_card_payment_method_id: "pm_card", email_card_brand: "visa", email_card_last4: "4242")
      followers!(400)
      draft = email!
      allow(Stripe::PaymentIntent).to receive(:create).and_raise(Stripe::CardError.new("Your card was declined.", nil))

      expect { FollowerEmailSender.send!(draft, owner, buy_blocks: 1, purchase_token: "abc") }
        .to raise_error(FollowerEmailSender::Error, "The card was declined. Nothing was charged, and no emails were added. The email wasn't sent.")
      expect(draft.reload).to be_draft
      expect(organization.follower_email_blocks).to be_empty
      expect(draft.follower_email_deliveries).to be_empty
    end

    it "adds a pack once for a payment, however many times it is reported, and keeps the card" do
      intent = paid_intent(packs: 2, amount: 2_000)
      first = EmailPackPurchase.settle!(intent)
      again = EmailPackPurchase.settle!(intent)

      expect(again).to eq(first)
      expect(organization.follower_email_blocks.sole).to have_attributes(emails: 2_000, price_cents: 2_000, paid_by: "card")
      expect(EmailPackPurchase.card(organization.reload)).to eq(brand: "Visa", last4: "4242")

      unpaid = Stripe::PaymentIntent.construct_from(id: "pi_no", status: "requires_payment_method", amount: 1_000, metadata: intent.metadata.to_h)
      expect(EmailPackPurchase.settle!(unpaid)).to be_nil
      expect(organization.follower_email_blocks.count).to eq(1)
    end

    it "prices each email at the pack it came from, oldest pack first" do
      organization.follower_email_blocks.create!(bought_by: owner, paid_by: "card", emails: 1_000, price_cents: 1_000)
      organization.follower_email_blocks.create!(bought_by: owner, paid_by: "card", emails: 1_000, price_cents: 500)

      expect(EmailCost.cents_between(organization, 0, 142)).to eq(142)
      expect(EmailCost.cents_between(organization, 900, 200)).to eq(150)
      expect(EmailCost.cents_between(organization, 1_000, 100)).to eq(50)
      # Past the last pack, at what a pack costs today.
      expect(EmailCost.cents_between(organization, 2_000, 100)).to eq(100)
    end

    it "gives a pack back only while none of it is used, and refunds the card" do
      first = EmailPackPurchase.settle!(paid_intent(packs: 1, amount: 1_000, id: "pi_one"))
      second = EmailPackPurchase.settle!(paid_intent(packs: 1, amount: 1_000, id: "pi_two"))
      followers!(300)
      delivered!(FollowerEmailSender.send!(email!, owner))

      # 50 of the first pack are used; the second is untouched.
      expect(first.reload.untouched?).to be(false)
      expect(second.reload.untouched?).to be(true)
      expect { EmailPackPurchase.give_back!(first, by: owner) }.to raise_error(EmailPackPurchase::Error, "Some of this pack is used, so it can't be given back.")

      expect(Stripe::Refund).to receive(:create).with({ payment_intent: "pi_two" }, { idempotency_key: "email-pack-refund-#{second.id}" })
                                                .and_return(Stripe::Refund.construct_from(id: "re_two"))
      EmailPackPurchase.give_back!(second, by: owner)
      expect(second.reload).to have_attributes(stripe_refund_id: "re_two", refunded_by: owner)
      expect(second).to be_refunded
      expect(FollowerEmailAllowance.new(organization).paid_left).to eq(950)
      expect(CocoScoutLedgerEntry.where(entry_type: "newsletter_emails").sum(:amount_cents)).to eq(1_000)
      expect { EmailPackPurchase.give_back!(second, by: owner) }.to raise_error(EmailPackPurchase::Error, "This pack was already given back.")
    end

    it "mentions Pro only to an organization that keeps buying" do
      expect(FollowerEmailBlock.keeps_buying?(organization)).to be(false)
      organization.follower_email_blocks.create!(bought_by: owner, paid_by: "card", emails: 2_000, price_cents: 2_000)
      organization.follower_email_blocks.create!(bought_by: owner, paid_by: "card", emails: 5_000, price_cents: 5_000, created_at: 40.days.ago)
      expect(FollowerEmailBlock.keeps_buying?(organization)).to be(false)
      organization.follower_email_blocks.create!(bought_by: owner, paid_by: "card", emails: 5_000, price_cents: 5_000)
      expect(FollowerEmailBlock.keeps_buying?(organization)).to be(true)
    end
  end

  describe "the ticket line" do
    let!(:organization) { create(:organization, owner: owner, name: "Dan Feltey") }

    it "is the organization's own lowest ticket price on sale now, and isn't there with nothing on sale" do
      expect(TicketLine.words(organization)).to be_nil

      production = create(:production, organization: organization, name: "The Magic Toybox")
      show = create(:show, production: production, date_and_time: 5.days.from_now)
      listing = TicketListing.create!(show: show, status: "on_sale")
      listing.ticket_tiers.create!(name: "Front row", price_cents: 3_500)
      listing.ticket_tiers.create!(name: "General", price_cents: 2_000)
      listing.ticket_tiers.create!(name: "Guest", price_cents: 0)

      expect(TicketLine.words(organization.reload)).to eq("One ticket to The Magic Toybox is $20, the price of 2,000 emails.")
    end
  end
end
