# frozen_string_literal: true

# Buying a pack of emails for Newsletters (FollowerEmailBlock; step 3, Tim
# 2026-12-06: "Let them buy email packs").
#
#   - On Pro a pack goes on the next monthly bill (add_to_bill!): nothing is
#     charged when it is bought.
#   - On the Producer plan there is no monthly bill, so a pack is paid by
#     card when it is bought, and the card is kept for next time. The first
#     time the page takes the card (start!, then settle! when the payment is
#     in); after that the kept card is charged in one press (charge!). A Pro
#     organization with a monthly bill unpaid buys the same way, at its own
#     price (FollowerEmailBlock.by_card?).
#
# A pack is given back only while none of it is used (give_back!), by a
# superadmin: its emails leave with it.
class EmailPackPurchase
  class Error < StandardError; end

  KIND = "email_pack"
  MOST_PACKS = 50

  def self.amount_cents(organization, packs)
    packs.to_i * FollowerEmailBlock.price_cents_for(organization)
  end

  # The card it bought with last, to show: { brand:, last4: }, or nil.
  def self.card(organization)
    return nil if organization.email_card_payment_method_id.blank?

    { brand: organization.email_card_brand.to_s.titleize.presence || "Card", last4: organization.email_card_last4 }
  end

  # On Pro: onto the next monthly bill.
  def self.add_to_bill!(organization, packs:, by:, follower_email: nil)
    packs = checked(packs)
    raise Error, "Email credits are paid by card for #{organization.name}." if FollowerEmailBlock.by_card?(organization)

    organization.follower_email_blocks.create!(emails: packs * FollowerEmailBlock::EMAILS, price_cents: amount_cents(organization, packs),
                                               paid_by: "bill", bought_by: by, follower_email: follower_email)
  end

  # A payment for the page to finish with the card typed there. Nothing is
  # added until it is in (settle!).
  def self.start!(organization, packs:, by:, follower_email: nil)
    packs = checked(packs)
    raise Error, "Email credits go on #{organization.name}'s monthly bill." unless FollowerEmailBlock.by_card?(organization)

    ensure_customer!(organization, by)
    Stripe::PaymentIntent.create(
      amount: amount_cents(organization, packs), currency: "usd", customer: organization.stripe_customer_id,
      allowed_payment_method_types: [ "card" ], setup_future_usage: "off_session", receipt_email: by&.email_address,
      description: description(packs), metadata: metadata(organization, packs, by, follower_email)
    )
  rescue Stripe::StripeError => e
    Rails.logger.error("[EmailPackPurchase] start for org #{organization.id}: #{e.message}")
    raise Error, "We couldn't start the payment. Please try again."
  end

  # With the card it kept: charged now, and the pack is added. `token` is the
  # window's own, so pressing twice charges once.
  def self.charge!(organization, packs:, by:, token:, follower_email: nil)
    packs = checked(packs)
    raise Error, "Email credits go on #{organization.name}'s monthly bill." unless FollowerEmailBlock.by_card?(organization)
    raise Error, "Add a card first." if organization.email_card_payment_method_id.blank? || organization.stripe_customer_id.blank?

    intent = Stripe::PaymentIntent.create(
      { amount: amount_cents(organization, packs), currency: "usd", customer: organization.stripe_customer_id,
        payment_method: organization.email_card_payment_method_id, confirm: true, off_session: true,
        receipt_email: by&.email_address, description: description(packs),
        metadata: metadata(organization, packs, by, follower_email) },
      { idempotency_key: "email-pack-#{organization.id}-#{token.presence || SecureRandom.hex(8)}" }
    )
    raise Error, "The card on file needs to be confirmed by its owner. Choose \"Use another card\" and enter it again." unless intent.status == "succeeded"

    settle!(intent)
  rescue Stripe::CardError => e
    Rails.logger.info("[EmailPackPurchase] card declined for org #{organization.id}: #{e.message}")
    raise Error, "The card was declined. Nothing was charged, and no email credits were added."
  rescue Stripe::StripeError => e
    Rails.logger.error("[EmailPackPurchase] charge for org #{organization.id}: #{e.message}")
    raise Error, "The payment didn't go through. Nothing was charged, and no email credits were added."
  end

  # The payment is in: the pack, once. The page's return and the payment
  # webhook may both call this; the second finds the first's pack.
  def self.settle!(intent)
    intent = Stripe::PaymentIntent.retrieve(intent) if intent.is_a?(String)
    return nil unless intent.status == "succeeded" && intent.metadata["type"] == KIND

    organization = Organization.find_by(id: intent.metadata["organization_id"])
    return nil unless organization

    existing = FollowerEmailBlock.find_by(stripe_payment_intent_id: intent.id)
    return existing if existing

    packs = intent.metadata["packs"].to_i
    charge = intent.latest_charge
    charge = Stripe::Charge.retrieve(charge) if charge.is_a?(String)
    block = organization.follower_email_blocks.create!(
      emails: packs * FollowerEmailBlock::EMAILS, price_cents: intent.amount, paid_by: "card",
      stripe_payment_intent_id: intent.id, receipt_url: charge&.receipt_url,
      bought_by: User.find_by(id: intent.metadata["user_id"]),
      follower_email: organization.follower_emails.find_by(id: intent.metadata["follower_email_id"])
    )
    keep_card!(organization, intent.payment_method, charge)
    block
  rescue ActiveRecord::RecordNotUnique
    FollowerEmailBlock.find_by(stripe_payment_intent_id: intent.id)
  end

  # The card stays for the next pack: its id, and what to call it.
  def self.keep_card!(organization, payment_method, charge = nil)
    id = payment_method.respond_to?(:id) ? payment_method.id : payment_method
    return if id.blank?

    card = charge&.payment_method_details&.card
    card ||= Stripe::PaymentMethod.retrieve(id).card
    organization.update!(email_card_payment_method_id: id, email_card_brand: card&.brand, email_card_last4: card&.last4)
  rescue Stripe::StripeError => e
    Rails.logger.error("[EmailPackPurchase] keeping the card for org #{organization.id}: #{e.message}")
  end

  # Taken off: the next pack requests a card.
  def self.remove_card!(organization)
    id = organization.email_card_payment_method_id
    organization.update!(email_card_payment_method_id: nil, email_card_brand: nil, email_card_last4: nil)
    Stripe::PaymentMethod.detach(id) if id.present?
  rescue Stripe::StripeError => e
    Rails.logger.error("[EmailPackPurchase] removing the card for org #{organization.id}: #{e.message}")
  end

  # A pack bought by mistake, given back while none of it is used: the money
  # goes back to the card, or the pack leaves the bill, and its emails leave.
  def self.give_back!(block, by:)
    raise Error, "This purchase was already given back." if block.refunded?
    raise Error, "Some of these email credits are used, so the purchase can't be given back." unless block.untouched?

    refund_id = nil
    if block.card? && block.stripe_payment_intent_id.present?
      refund_id = Stripe::Refund.create({ payment_intent: block.stripe_payment_intent_id }, { idempotency_key: "email-pack-refund-#{block.id}" }).id
    end
    block.update!(refunded_at: Time.current, refunded_by: by, stripe_refund_id: refund_id)
    block
  rescue Stripe::StripeError => e
    raise Error, "The refund didn't go through: #{e.message}"
  end

  def self.checked(packs)
    packs = packs.to_i
    raise Error, "Choose how many email credits to purchase." unless packs.between?(1, MOST_PACKS)

    packs
  end

  def self.description(packs)
    "#{ActiveSupport::NumberHelper.number_to_delimited(packs * FollowerEmailBlock::EMAILS)} email credits for Newsletters"
  end

  def self.metadata(organization, packs, by, follower_email)
    { type: KIND, organization_id: organization.id, packs: packs, user_id: by&.id, follower_email_id: follower_email&.id }
  end

  def self.ensure_customer!(organization, by)
    return if organization.stripe_customer_id.present?

    customer = Stripe::Customer.create(name: organization.name, email: by&.email_address, metadata: { organization_id: organization.id })
    organization.update!(stripe_customer_id: customer.id)
  end

  private_class_method :checked, :description, :metadata, :ensure_customer!
end
