# frozen_string_literal: true

module Ticketing
  # "Plans and renewals", under Ticket packages (the 1.7 plan's §7), and the
  # same for one person on a patron's page: every payment the organization's
  # buyers have agreed to on a saved card. Payments that failed, payments
  # coming up, and memberships about to renew, across memberships
  # (Ticketing::PaymentPlans) and seasons and multi-show passes paid over
  # time (Ticketing::SeatPayments). Monthly donations are on Donations.
  class PlansPage
    KINDS = %w[membership_renewal membership_monthly over_time].freeze
    DUE_WITHIN = 7
    RENEWING_WITHIN = 30

    # One row: the person, what the plan is for, the line about the
    # payment, and what the row's one dot menu holds.
    Row = Data.define(:plan, :payment, :name, :email, :what, :detail)

    attr_reader :organization, :patron

    def initialize(organization, patron: nil, today: SeatPayments.today_for(organization))
      @organization = organization
      @patron = patron
      @today = today
    end

    def plans
      @plans ||= begin
        scope = TicketPaymentPlan.where(organization_id: organization.id, kind: KINDS, status: "active").includes(:payments, :patron, :subject)
        scope = scope.where(patron_id: patron.id).or(scope.where(email: patron.email_list)) if patron
        scope.to_a
      end
    end

    def any? = plans.any?

    # Payments the card was tried for and didn't go through.
    def failed
      @failed ||= rows_for { |payment| payment.status == "failed" }
    end

    # Payments in the next seven days, on seasons, passes, and monthly memberships.
    def due
      @due ||= rows_for(plans.reject { |plan| plan.kind == "membership_renewal" }) { |payment| payment.status == "due" && payment.due_on <= @today + DUE_WITHIN }
    end

    # Memberships whose card is charged in the next thirty days.
    def renewing
      @renewing ||= rows_for(plans.select { |plan| plan.kind == "membership_renewal" }) { |payment| payment.status == "due" && payment.due_on <= @today + RENEWING_WITHIN }
    end

    # What's still to come on seasons and passes paid over time.
    def to_come_cents
      plans.select(&:over_time?).sum { |plan| plan.payments.select { |payment| payment.status.in?(%w[due failed]) }.sum(&:total_cents) }
    end

    def numbers
      { renewing: plans.count { |plan| plan.kind == "membership_renewal" }, renewing_soon: renewing.size,
        over_time: plans.count(&:over_time?), monthly: plans.count { |plan| plan.kind == "membership_monthly" },
        to_come_cents: to_come_cents, failed: failed.size }
    end

    def what(plan)
      subject = plan.subject
      return subject.level.name if subject.is_a?(TicketMembership)

      SeatPayments.pass_for(subject)&.name || "A season or pass"
    end

    private

    def rows_for(list = plans)
      rows = list.flat_map do |plan|
        plan.payments.select { |payment| yield payment }.map do |payment|
          Row.new(plan: plan, payment: payment, name: plan.name.presence || plan.email, email: (plan.email if plan.name.present?), what: what(plan), detail: detail(plan, payment))
        end
      end
      rows.sort_by { |row| [ row.payment.due_on, row.plan.id ] }
    end

    def detail(plan, payment)
      amount = SeatPayments.money(payment.total_cents.to_i.positive? ? payment.total_cents : payment.amount_cents)
      day = SeatPayments.day(payment.due_on)
      count = plan.over_time? ? "Payment #{payment.position} of #{plan.payments_count}" : (plan.kind == "membership_monthly" ? "A month's payment" : "Renewal")
      if payment.status == "failed"
        tries = payment.tries == 1 ? "tried once" : "tried #{payment.tries} times"
        "#{count}, #{amount} · due #{day} · #{tries}"
      else
        "#{count} · #{day} · #{amount}"
      end
    end
  end
end
