# frozen_string_literal: true

module Ticketing
  # Giving a donation and what follows (Tim, 2026-12-08). By card a donation
  # is one more line on a checkout's payment (TicketPurchase): set! puts it
  # on a ticket checkout, start_page! opens one with no show for the
  # donation page. Paid, its money goes to the organization's balance and
  # straight to Donations in the books: income on the day it is given, not
  # held until the show as ticket money is. It counts as one paid ticket:
  # our 50¢ and the card processing come out of the gift, or whoever gave
  # it chose to cover them (TicketDonation.quote). Cash at the door is
  # recorded with no fees (record_cash!).
  #
  # While a campaign runs (1.6, DonationCampaign), a donation requested at
  # checkout, while working the door, or on the donation page goes to it,
  # and its money to the campaign's fund. A donation that came by check,
  # cash, bank transfer, grant, or as goods and services is recorded by
  # hand (record!): no card, no fees, and it is in Books the same day.
  class Donations
    class Error < StandardError; end

    PAGE_HOLD = 30.minutes

    # The donation on a ticket checkout: set, changed, or (amount 0) taken
    # off. covered is the person's answer to "cover the fees?": nil while
    # they haven't answered (the checkout waits for it, DonationCheckout).
    def self.set!(order, amount_cents:, covered: nil)
      purchase = order.ticket_purchase
      raise Error, "This order can't be changed anymore." unless purchase && order.pending? && !order.hold_expired?

      listing = order.ticket_listing
      settings = DonationSettings.for(listing)
      at_door = order.channel.start_with?("door_")
      raise Error, "Donations aren't requested for this show." unless at_door ? settings.at_door? : settings.at_checkout?

      amount = amount_cents.to_i
      purchase.transaction do
        donation = purchase.ticket_donations.find_by(status: "pending")
        if amount.zero?
          donation&.destroy!
        else
          check_amount!(amount)
          donation ||= purchase.ticket_donations.build(organization: order.organization)
          donation.update!(ticket_order: order, ticket_listing: listing, production: listing.production,
                           channel: at_door ? order.channel : "checkout", amount_cents: amount,
                           fees_covered: covered == true && settings.cover_fees?, fees_asked: covered.nil? && settings.cover_fees?,
                           cover_rounding: settings.rounding, **purpose(DonationCampaign.requested(order.organization, at_door ? :at_door : :at_checkout)),
                           tax_receipt: settings.tax_receipts?, recorded_by_id: order.issued_by_id)
        end
        purchase.update!(donation_declined: false) if purchase.donation_declined?
        purchase.price!
      end
      purchase.ticket_donations.find_by(status: "pending")
    end

    # "No donation today": the choice is made, and any donation comes off.
    def self.decline!(order)
      set!(order, amount_cents: 0)
      order.ticket_purchase.update!(donation_declined: true)
      nil
    end

    # A donation by itself: a checkout with no order, as a membership's is.
    # From the organization's donation page, or (listing and a door channel)
    # from the door with no ticket. covered is nil until the person answers.
    #
    # campaign: the campaign whose own page it was given on. Without one,
    # it goes to whichever campaign is requested in that place just now.
    def self.start_page!(organization:, amount_cents:, covered: nil, listing: nil, channel: "page", by: nil, campaign: nil, donor_name: nil, donor_email: nil)
      settings = listing ? DonationSettings.for(listing) : DonationSettings.for_organization(organization)
      raise Error, "Donations aren't requested for this show." if listing && !settings.at_door?
      if campaign
        raise Error, "#{campaign.name} isn't taking donations right now." unless campaign.organization_id == organization.id && campaign.taking_donations? && TicketingProfile.for(organization).donations_enabled?
      else
        raise Error, "#{organization.name} isn't taking donations here right now." unless listing || settings.page?
        campaign = DonationCampaign.requested(organization, listing ? :at_door : :on_page)
      end

      check_amount!(amount_cents.to_i)
      ActiveRecord::Base.transaction do
        purchase = TicketPurchase.create!(organization: organization, channel: listing ? "door" : "online", expires_at: PAGE_HOLD.from_now)
        purchase.ticket_donations.create!(organization: organization, channel: channel, amount_cents: amount_cents.to_i,
                                          ticket_listing: listing, production: listing&.production, recorded_by: by, **purpose(campaign),
                                          donor_name: donor_name.to_s.squish.presence,
                                          donor_email: (donor_email.to_s.strip.downcase if donor_email.to_s.strip.match?(URI::MailTo::EMAIL_REGEXP)),
                                          fees_covered: covered == true && settings.cover_fees?, fees_asked: covered.nil? && settings.cover_fees?,
                                          cover_rounding: settings.rounding, tax_receipt: settings.tax_receipts?)
        purchase.price!
      end
    end

    # The donation on such a checkout, changed: another amount, or the
    # answer to "cover the fees?".
    def self.change_page!(purchase, amount_cents:, covered: nil)
      donation = purchase.ticket_donations.find_by(status: "pending")
      raise Error, "This donation can't be changed anymore." unless donation && purchase.pending? && !purchase.hold_expired?

      check_amount!(amount_cents.to_i)
      settings = DonationCheckout.for_purchase(purchase).settings
      purchase.transaction do
        donation.update!(amount_cents: amount_cents.to_i, fees_covered: covered == true && settings.cover_fees?,
                         fees_asked: covered.nil? && settings.cover_fees?, cover_rounding: settings.rounding)
        purchase.price!
      end
      donation
    end

    # Cash counted at the door: no fees, as a cash ticket carries none.
    # Whether a cash donation of this size can be recorded for this date.
    # A sale that carries one checks first, before any ticket is sold.
    def self.check_cash!(listing, amount_cents)
      raise Error, "Donations aren't requested for this show." unless DonationSettings.for(listing).at_door?

      check_amount!(amount_cents.to_i)
    end

    def self.record_cash!(listing:, amount_cents:, by:, order: nil, donor_name: nil, donor_email: nil)
      settings = DonationSettings.for(listing)
      check_cash!(listing, amount_cents)
      donation = TicketDonation.create!(organization: listing.organization, ticket_listing: listing, production: listing.production,
                                        ticket_order: order, channel: "door_cash", amount_cents: amount_cents.to_i,
                                        donor_name: donor_name.to_s.squish.presence || order&.buyer_name,
                                        donor_email: donor_email.presence || order&.buyer_email,
                                        **purpose(DonationCampaign.requested(listing.organization, :at_door)),
                                        tax_receipt: settings.tax_receipts?, recorded_by: by)
      donation.price!
      settle!(donation, paid_at: Time.current, order: order)
      donation
    end

    # A donation that came another way, recorded by hand (1.6): a check,
    # cash, a bank transfer, a grant, or goods and services. No card is
    # charged and there are no fees; it is in Books on the day it was
    # received, and counts toward the donor's year-end letter.
    #   how          one of TicketDonation::RECORDED's keys
    #   purpose      a DonationCampaign, a Fund, or nil for General
    #   thank_you    send the thank-you, when there is an address to send it to
    def self.record!(organization:, how:, by:, amount_cents: 0, donor_name: nil, donor_email: nil, received_on: nil,
                     check_number: nil, description: nil, purpose: nil, thank_you: true)
      raise Error, "Choose how the donation came." unless TicketDonation::RECORDED.key?(how.to_s)

      zone = ActiveSupport::TimeZone[organization.time_zone.presence || "UTC"] || Time.zone
      day = received_on.presence && (received_on.is_a?(Date) ? received_on : (Date.parse(received_on.to_s) rescue nil))
      raise Error, "Enter the day it was received." if received_on.present? && day.nil?
      day ||= zone.today
      raise Error, "The day it was received can't be after today." if day > zone.today
      raise Error, "Your books are closed through #{BooksLock.label(organization)}. Choose a later day, or unlock them." if BooksLock.locked?(organization, day)

      campaign = purpose if purpose.is_a?(DonationCampaign)
      fund = purpose.is_a?(Fund) ? purpose : campaign&.fund
      raise Error, "That campaign or fund is not one of yours." if [ campaign, fund ].compact.any? { |record| record.organization_id != organization.id }

      email = donor_email.to_s.strip.downcase.presence
      raise Error, "Check the email address, or leave it blank." if email && !email.match?(URI::MailTo::EMAIL_REGEXP)

      donation = TicketDonation.new(organization: organization, channel: how.to_s, amount_cents: amount_cents.to_i,
                                    donor_name: donor_name.to_s.squish.presence, donor_email: email,
                                    check_number: (check_number.to_s.squish.presence unless how.to_s.in?(%w[cash in_kind])),
                                    description: description.to_s.squish.presence,
                                    donation_campaign: campaign, fund: fund, recorded_by: by,
                                    # A grant is not a gift from a person: no tax sentence, and no letter.
                                    tax_receipt: how.to_s != "grant" && DonationSettings.for_organization(organization).tax_receipts?)
      raise Error, "#{donation.errors.full_messages.to_sentence}." unless donation.valid?

      ActiveRecord::Base.transaction do
        donation.save!
        donation.price!
        donation.update!(status: "paid", paid_at: zone.local(day.year, day.month, day.day, 12))
        post_money!(donation)
      end
      thank!(donation) if thank_you && donation.donor_email.present? && !donation.grant?
      donation
    end

    # A recorded donation taken back off: entered by mistake, or the check
    # did not clear. Its entry in Books is reversed, never edited.
    def self.remove_recorded!(donation)
      raise Error, "Only a donation recorded by hand can be removed. One given by card is refunded." unless donation.recorded?
      raise Error, "This donation was already removed." unless donation.paid?
      if BooksLock.locked?(donation.organization, donation.paid_at.to_date)
        raise Error, "Your books are closed through #{BooksLock.label(donation.organization)}, and this donation is dated before that."
      end

      ActiveRecord::Base.transaction do
        donation.update!(status: "canceled")
        LedgerPosting.unpost!(source: donation, kind: "sale")
      end
      donation
    end

    # The money arrived (or the cash was counted). Idempotent.
    def self.settle!(donation, paid_at:, order: nil)
      settled = false
      donation.with_lock do
        next unless donation.pending?

        order ||= donation.ticket_order
        donation.update!(status: "paid", paid_at: paid_at,
                         donor_name: donation.donor_name.presence || order&.buyer_name,
                         donor_email: donation.donor_email.presence || order&.buyer_email)
        post_money!(donation)
        settled = true
      end
      return donation unless settled

      # A thank-you for a donation this size (1.7), before the receipt that states its value.
      DonationThanks.issue!(donation)

      TicketSalesSync.sync!(donation.ticket_listing.show) if donation.ticket_listing&.show
      thank!(donation)
      donation
    end

    # The thank-you. A gift given with tickets rides in their email (one
    # email, not two); a gift by itself gets its own, when there is an
    # address to send it to.
    def self.thank!(donation)
      return if donation.donor_email.blank?

      # A month of a monthly donation gets a receipt that says how to stop
      # (MonthlyGiving); the first month's goes once its card is kept.
      if (plan = MonthlyGiving.plan_for(donation))
        return plan.status == "pending" ? nil : MonthlyGiving.receipt!(plan, donation)
      end

      TicketDonationMailer.thank_you(donation).deliver_later unless rides_with_tickets?(donation)
      donation.update_columns(receipt_sent_at: Time.current)
    end

    # Its order is sending a confirmation that carries the thank-you.
    def self.rides_with_tickets?(donation)
      order = donation.ticket_order
      order.present? && donation.ticket_purchase_id.present? && order.ticket_purchase_id == donation.ticket_purchase_id &&
        order.buyer_email.present? && order.tickets.any?
    end

    # The donor gets all of it back; the organization gives back what it
    # received and the processing (the card processor keeps that), and our
    # 50¢ is waived: the rule a pass refund follows (TicketPassCredits.refund!).
    def self.refund!(donation, by: nil)
      raise Error, "Only a donation that was given can be refunded." unless donation.paid?

      organization = donation.organization
      amount = donation.total_cents
      waived = donation.cash? ? 0 : donation.platform_fee_cents
      debit = amount - waived
      intent_id = donation.ticket_purchase&.stripe_payment_intent_id
      unless donation.cash?
        OrgCashEntry.with_org_lock(organization) do
          # The same rule as a ticket refund once its money is out
          # (TicketOrderRefund.reserve!): what this donation put in the
          # balance has to be there still, or the refund is refused, never
          # paid from someone else's money. Card processing is not given
          # back on a refund, so the debit is a little more than that; the
          # difference is the organization's own cost, as it is on a ticket.
          # Its own money, still waiting its two days, counts.
          available = OrgCashEntry.available_cents(organization) + CocoScoutBalance.own_settling_cents(donation, "donation")
          if available < [ donation.org_net_cents, debit ].min
            raise Error, "Your CocoScout balance has #{ActiveSupport::NumberHelper.number_to_currency([ available, 0 ].max / 100.0)}, " \
                         "not enough to refund #{ActiveSupport::NumberHelper.number_to_currency(debit / 100.0)}. " \
                         "This donation's money was already spent or withdrawn."
          end
          OrgCashEntry.post!(organization: organization, entry_type: "donation_refund", amount_cents: -debit, source: donation,
                             description: "Donation refunded, #{donation.for_words}")
        end
      end
      stripe_refund = if !donation.cash? && amount.positive? && intent_id.present?
        Stripe::Refund.create({ payment_intent: intent_id, amount: amount, metadata: { ticket_donation_id: donation.id } },
                              { idempotency_key: "donation-refund-#{donation.id}" })
      end

      ActiveRecord::Base.transaction do
        donation.update!(status: "refunded", refunded_cents: amount, refund_org_debit_cents: debit,
                         stripe_refund_id: stripe_refund&.id, refunded_at: Time.current)
        LedgerPosting.post!(organization: organization, source: donation, kind: "refund", entry_date: Date.current, cash_date: Date.current,
                            memo: "Donation refunded, #{donation.for_words}", lines: [
                              { account: (donation.cash? ? :door_cash : :cocoscout_balance), amount_cents: -debit },
                              { account: :donation_income, amount_cents: amount, **dims(donation) },
                              { account: :ticketing_fees, amount_cents: -waived }
                            ])
      end
      CocoScoutLedgerPoster.post_for!(donation.reload)
      TicketSalesSync.sync!(donation.ticket_listing.show) if donation.ticket_listing&.show
      donation
    rescue Stripe::StripeError => e
      OrgCashEntry.unpost!(source: donation, entry_type: "donation_refund")
      raise Error, "The card processor couldn't refund it: #{e.message}"
    end

    def self.check_amount!(amount)
      return if amount.between?(TicketDonation::MIN_CENTS, TicketDonation::MAX_CENTS) && (amount % 100).zero?

      raise Error, "Enter a donation in whole dollars, from $1 to $10,000."
    end

    # The whole of what was paid is the gift: the balance gets what the
    # organization receives, and the fees are an expense.
    #
    # Recorded by hand, the money is wherever it was put: the bank for a
    # check, a transfer, or a grant, and door cash for cash. Goods and
    # services with a stated value are income and the same spending at
    # once, since what was given was used, and no money moved.
    def self.post_money!(donation)
      return unless donation.total_cents.positive?

      organization = donation.organization
      unless donation.no_fees?
        OrgCashEntry.post!(organization: organization, entry_type: "donation", amount_cents: donation.org_net_cents, source: donation,
                           description: "Donation, #{donation.for_words}", occurred_at: donation.paid_at)
      end
      day = donation.paid_at.in_time_zone(organization.time_zone.presence || "UTC").to_date
      day = donation.paid_at.to_date unless donation.recorded?
      received_in = if donation.in_kind? then :in_kind_costs
      elsif donation.recorded? then donation.channel == "cash" ? :door_cash : :bank
      else donation.cash? ? :door_cash : :cocoscout_balance
      end
      income = donation.in_kind? ? :in_kind_income : (donation.grant? ? :grant_income : :donation_income)
      LedgerPosting.post!(organization: organization, source: donation, kind: "sale",
                          entry_date: day, cash_date: (donation.in_kind? ? nil : day),
                          memo: "#{donation.recorded? ? donation.recorded_words.sub('Recorded: ', 'Donation recorded, ') : 'Donation'}, #{donation.for_words}", lines: [
                            { account: received_in, amount_cents: donation.org_net_cents, **(donation.in_kind? ? dims(donation) : {}) },
                            { account: :ticketing_fees, amount_cents: donation.platform_fee_cents + donation.processing_cents },
                            { account: income, amount_cents: -donation.total_cents, **dims(donation) }
                          ])
    end

    # The show and production a gift is counted under in the books, and
    # the fund its money is kept in.
    def self.dims(donation)
      { show: donation.ticket_listing&.show, production: donation.production, fund_id: donation.fund_id }.compact
    end

    # The campaign a donation goes to and the fund its money is kept in.
    def self.purpose(campaign)
      campaign ? { donation_campaign: campaign, fund: campaign.fund } : {}
    end

    private_class_method :check_amount!, :post_money!, :dims, :purpose
  end
end
