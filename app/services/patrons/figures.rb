# frozen_string_literal: true

module Patrons
  # A patron's figures for lists and the top of the patron's page: first
  # and last visit, tickets purchased, dates attended, money spent, money
  # given, and whether the patron is a member or a subscriber now.
  #
  # Worked out each night and when a patron's page opens (the 1.7 plan's §3,
  # from the review): never kept in step by each service that touches an
  # order, which would drift.
  #
  # "Dates attended" counts dates on which a ticket from the patron's orders
  # was checked in; it never claims the buyer was the one in the seat. A
  # "visit" is a date the patron held a ticket for that has happened.
  module Figures
    module_function

    def refresh!(patron)
      apply!(patron, compute(patron.organization, [ patron.id ])[patron.id] || empty)
      patron
    end

    def refresh_all!(organization)
      figures = compute(organization)
      organization_patrons(organization).find_each { |patron| apply!(patron, figures[patron.id] || empty) }
    end

    def empty
      { tickets_count: 0, dates_attended: 0, spent_cents: 0, given_cents: 0, gifts_count: 0, member: false, subscriber: false, last_visit_at: nil }
    end

    # { patron id => figures }, in a handful of grouped queries however
    # many patrons there are.
    def compute(organization, patron_ids = nil)
      narrow = ->(scope) { patron_ids ? scope.where(patron_id: patron_ids) : scope.where.not(patron_id: nil) }
      orders = narrow.call(organization.ticket_orders.where(status: TicketOrder::WAS_PAID))
      tickets = Ticket.joins(:ticket_order).merge(orders)
      held = tickets.where(status: Ticket::SOLD_STATUSES)
      figures = Hash.new { |hash, id| hash[id] = empty }

      held.group("ticket_orders.patron_id").count.each { |id, count| figures[id][:tickets_count] = count }
      tickets.where.not(checked_in_at: nil).group("ticket_orders.patron_id").distinct.count("ticket_orders.ticket_listing_id")
             .each { |id, count| figures[id][:dates_attended] = count }
      held.joins(ticket_order: { ticket_listing: :show }).where("shows.date_and_time <= ?", Time.current)
          .group("ticket_orders.patron_id").maximum("shows.date_and_time").each { |id, at| figures[id][:last_visit_at] = at }

      spent = Hash.new(0)
      orders.where.not(channel: "comp").group(:patron_id).sum("ticket_orders.total_cents - ticket_orders.refunded_cents").each { |id, cents| spent[id] += cents }
      narrow.call(organization.ticket_memberships.where.not(paid_at: nil)).group(:patron_id).sum(:total_cents).each { |id, cents| spent[id] += cents }
      narrow.call(TicketPassHolding.where(organization_id: organization.id).where.not(paid_at: nil))
            .group(:patron_id).sum("ticket_pass_holdings.total_cents - ticket_pass_holdings.refunded_cents").each { |id, cents| spent[id] += cents }
      narrow.call(CourseRegistration.where.not(paid_at: nil)).joins(course_offering: :production).where(productions: { organization_id: organization.id })
            .group("course_registrations.patron_id").sum("course_registrations.amount_cents - COALESCE(course_registrations.refunded_cents, 0)")
            .each { |id, cents| spent[id] += cents }
      spent.each { |id, cents| figures[id][:spent_cents] = [ cents.to_i, 0 ].max }

      gifts = narrow.call(organization.ticket_donations.was_given)
      gifts.group(:patron_id).sum("ticket_donations.amount_cents - ticket_donations.refunded_cents").each { |id, cents| figures[id][:given_cents] = [ cents.to_i, 0 ].max }
      gifts.where("ticket_donations.amount_cents > ticket_donations.refunded_cents").group(:patron_id).count.each { |id, count| figures[id][:gifts_count] = count }

      narrow.call(organization.ticket_memberships.active).where("ticket_memberships.ends_on >= ?", Date.current).distinct.pluck(:patron_id)
            .each { |id| figures[id][:member] = true }
      narrow.call(TicketSubscription.where(organization_id: organization.id).active).distinct.pluck(:patron_id).each { |id| figures[id][:subscriber] = true }
      figures
    end

    def apply!(patron, figures)
      changed = figures.reject { |key, value| patron[key] == value }
      patron.update_columns(changed.merge(figured_at: Time.current))
    end

    def organization_patrons(organization)
      Patron.where(organization_id: organization.id)
    end
  end
end
