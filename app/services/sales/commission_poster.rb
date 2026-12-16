# frozen_string_literal: true

module Sales
  # Posts a rep's commission from the records CocoScout is paid a fee on,
  # beside CocoScoutLedgerPoster and from the same records.
  #
  # What counts (Tim, 2026-12-16, "Yes, only those"): the 50 cents on every
  # ticket, multi-show pass, membership, donation, group sale, and course
  # registration; nonprofit plans (1.6); and email credits. Pro, the $3 and
  # $5 for people paid, card processing, bank debits, and withdrawals don't.
  #
  # It reads the records, not the ledger's totals: CocoScoutLedgerEntry mixes
  # our fee with card processing on a refund, and has email credits on a
  # monthly bill under usage. Sales::CommissionCheck compares the two.
  #
  # A refund or a dispute takes back what the sale earned, at the rate it
  # earned it, in the month it lands.
  class CommissionPoster
    SOURCES = %w[TicketOrder TicketPassHolding TicketMembership TicketDonation TicketRefund TicketMembershipRefund TicketGroupBooking
                 CourseRegistration FollowerEmailBlock BillingInvoice].freeze
    EMAIL_CREDITS_LINE = "email credits for Newsletters"
    FEE_CENTS = TicketPricing::PLATFORM_FEE_CENTS

    def self.post_for!(record)
      return unless record && SOURCES.include?(record.class.name)
      # With no rep anywhere on the organization there is nothing to work out.
      organization = organization_for(record)
      return if organization.nil? || !SalesAssignment.exists?(organization: organization)

      new(record, organization).post!
    rescue StandardError => e
      raise if Rails.env.test?

      # Never in the way of a sale. The nightly check posts what was missed.
      Rails.logger.error("[Sales::CommissionPoster] #{record.class.name} #{record.id}: #{e.class}: #{e.message}")
    end

    def self.organization_for(record)
      record.is_a?(CourseRegistration) ? record.course_offering&.production&.organization : record.organization
    end

    # Everything an organization was paid for since its first rep, again (or
    # only what changed since a time).
    def self.rebuild!(organization, since: nil)
      from = SalesAssignment.where(organization: organization).minimum(:starts_on)
      return unless from

      since = [ since, from.in_time_zone ].compact.max
      records_for(organization).each { |scope| scope.where(updated_at: since..).find_each { |record| post_for!(record) } }
    end

    def self.records_for(organization)
      courses = CourseRegistration.joins(course_offering: :production).where(productions: { organization_id: organization.id })
      [ TicketOrder, TicketPassHolding, TicketMembership, TicketDonation, TicketGroupBooking ].map { |type| type.where(organization_id: organization.id) } +
        [ courses, FollowerEmailBlock.where(organization_id: organization.id), BillingInvoice.where(organization_id: organization.id) ] +
        [ TicketRefund, TicketMembershipRefund ].map { |type| type.where(organization_id: organization.id) }
    end

    def initialize(record, organization)
      @record = record
      @organization = organization
    end

    def post!
      CommissionEntry.transaction do
        case @record
        when TicketRefund then give_back(root(@record.ticket_order), waived, @record.created_at)
        when TicketMembershipRefund then give_back(@record.ticket_membership, waived, @record.created_at)
        when FollowerEmailBlock then earn("email_credits", email_block_cents, @record.created_at)
        when BillingInvoice then earn("email_credits", email_credits_on_bill, @record.paid_at || Time.current)
        else sold
        end
      end
    end

    private

    # ---- sales ----

    def sold
      fee, at = sale
      earn("sale", fee, at, units: fee / FEE_CENTS)
      give_back(@record, given_back, refunded_at) if @record.respond_to?(:refunded_cents) && !@record.is_a?(TicketOrder)
      dispute
    end

    # [our fee, when it was paid]. The organization's credit in the cash
    # ledger is what says the money came through CocoScout.
    def sale
      case @record
      when TicketOrder
        counts = @record.exchanged_from_id.nil? && @record.money_path == "cocoscout" && cash("ticket_sale")
        [ counts ? @record.platform_fee_cents.to_i : 0, @record.paid_at || @record.created_at ]
      when TicketPassHolding then [ cash("pass_sale") ? @record.platform_fee_cents.to_i : 0, @record.paid_at || @record.created_at ]
      when TicketMembership then [ cash("membership_sale") ? @record.platform_fee_cents.to_i : 0, @record.paid_at || @record.created_at ]
      when TicketDonation then [ cash("donation") ? @record.platform_fee_cents.to_i : 0, @record.paid_at || @record.created_at ]
      when CourseRegistration
        [ cash("course_registration") ? @record.platform_fee_cents.to_i : 0, @record.paid_at || @record.registered_at || @record.created_at ]
      when TicketGroupBooking
        entry = cash("ticket_sale")
        [ entry ? -entry.amount_cents : 0, entry&.occurred_at || @record.created_at ]
      end
    end

    def email_block_cents
      @record.card? && @record.stripe_payment_intent_id.present? && !@record.refunded? ? @record.price_cents : 0
    end

    # The email credits on a monthly bill, once it's paid: never more than
    # was paid.
    def email_credits_on_bill
      return 0 if @record.status != "paid" || @record.given_back_in_full?

      cents = Array(@record.lines).select { |line| line["description"].to_s.include?(EMAIL_CREDITS_LINE) }.sum { |line| line["amount_cents"].to_i }
      [ cents, @record.amount_paid_cents.to_i ].min
    end

    def earn(kind, fee_cents, at, units: 0)
      assignment = SalesAssignment.on(@organization, at.to_date)
      fee_cents = 0 if assignment.nil?
      return if fee_cents.zero? && !posted?(@record, kind)

      rep = assignment&.sales_rep
      CommissionEntry.restate!(source: @record, kind: kind, rep: rep, organization: @organization, fee_cents: fee_cents,
                               percent: (Rate.percent(rep, @organization, at) if rep), earned_at: at, units: fee_cents.zero? ? 0 : units)
      Linker.first_sale!(@organization) if kind == "sale" && fee_cents.positive?
    end

    # ---- what comes back ----

    # Our fee the buyer got back. When the organization keeps the fees on a
    # refund, CocoScout kept its 50 cents, so the commission stays.
    def waived
      return 0 if @record.status == "failed" || cash(@record.is_a?(TicketRefund) ? "ticket_refund" : "membership_refund").nil?

      @record.platform_fee_waived_cents.to_i
    end

    # On a pass, a donation, and a course registration: the buyer got back
    # more than the organization gave up, and the part that is our fee.
    def given_back
      fee = @record.platform_fee_cents.to_i
      case @record
      when CourseRegistration
        back = cash("refund")
        back ? ((@record.refunded_cents || @record.total_cents).to_i + back.amount_cents).clamp(0, fee) : 0
      when TicketMembership then 0 # TicketMembershipRefund has it.
      else (@record.refunded_cents.to_i - @record.try(:refund_org_debit_cents).to_i).clamp(0, fee)
      end
    end

    def refunded_at = @record.try(:refunded_at) || Time.current

    def give_back(sale, fee_cents, at)
      first = earned_by(sale)
      return if first.nil? || (fee_cents.zero? && !posted?(@record, "refund"))

      CommissionEntry.restate!(source: @record, kind: "refund", rep: first.sales_rep, organization: @organization, fee_cents: -fee_cents,
                               percent: first.percent, earned_at: at, units: -(fee_cents / FEE_CENTS))
    end

    # A disputed charge: out when the bank takes the money, and back when
    # the dispute is won. A partly disputed one in proportion.
    def dispute
      taken = ChargeDispute.for(@record)
      first = earned_by(@record)
      return if taken.nil? || first.nil?

      left = first.fee_cents - refunded_already
      share = taken.amount_cents.to_i.positive? && @record.total_cents.to_i.positive? ? [ taken.amount_cents / @record.total_cents.to_f, 1 ].min : 1
      fee = taken.money_taken? ? (left * share).round : 0
      return if fee.zero? && !posted?(@record, "dispute")

      at = taken.money_taken? ? taken.created_at : taken.updated_at
      CommissionEntry.restate!(source: @record, kind: "dispute", rep: first.sales_rep, organization: @organization, fee_cents: -fee,
                               percent: first.percent, earned_at: at, units: -(fee / FEE_CENTS))
    end

    def refunded_already
      return @record.ticket_refunds.where.not(status: "failed").sum(:platform_fee_waived_cents) if @record.is_a?(TicketOrder)

      @record.is_a?(TicketMembership) ? 0 : given_back
    end

    # ---- reading ----

    # The order the buyer paid: one moved to another date carries no fee.
    def root(order)
      order = order.exchanged_from while order.exchanged_from_id
      order
    end

    def earned_by(sale)
      CommissionEntry.where(source_type: sale.class.polymorphic_name, source_id: sale.id, kind: "sale").order(:id).first
    end

    def posted?(record, kind)
      CommissionEntry.exists?(source_type: record.class.polymorphic_name, source_id: record.id, kind: kind)
    end

    def cash(type)
      OrgCashEntry.find_by(source_type: @record.class.polymorphic_name, source_id: @record.id, entry_type: type)
    end
  end
end
