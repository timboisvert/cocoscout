# frozen_string_literal: true

module Patrons
  # Everything a patron did at the organization, newest first: tickets and
  # which were used, memberships, season seats and passes, certificates,
  # donations, courses, and waitlists, under every email the patron has.
  # Gifts are left out for someone who can't read Ticketing's donations.
  class History
    # title, detail, amount_cents (nil for none), at, and where it opens
    # (kind: :order, :gift, :membership, :pass, :certificate, :course, nil).
    Row = Data.define(:title, :detail, :amount_cents, :at, :kind, :record)

    def initialize(patron, donations: true)
      @patron = patron
      @donations = donations
    end

    def rows
      @rows ||= (orders + received + memberships + holdings + certificates + registrations + waitlists + (@donations ? gifts : []))
                .sort_by { |row| row.at || Time.at(0) }.reverse
    end

    # What the patron holds now: a membership and when it ends, season
    # seats, passes with credits left, and certificates with something left.
    def holds
      now = []
      @patron.ticket_memberships.active.includes(:level).where("ends_on >= ?", Date.current).find_each do |membership|
        now << [ membership.level.name, "A member through #{day(membership.ends_on)}." ]
      end
      @patron.ticket_subscriptions.active.includes(:ticket_pass).find_each do |subscription|
        now << [ subscription.ticket_pass.name, "#{subscription.quantity == 1 ? '1 seat' : "#{subscription.quantity} seats"}#{" in #{subscription.zone_name}" if subscription.zone_name.present?}." ]
      end
      @patron.ticket_pass_holdings.active.includes(:ticket_pass).where("ends_on >= ?", Date.current).find_each do |holding|
        next if holding.credits_left.to_i.zero?

        now << [ holding.ticket_pass.name, "Good through #{day(holding.ends_on)}." ]
      end
      @patron.ticket_gift_certificates.where(voided_at: nil).find_each do |certificate|
        words = certificate_left(certificate)
        now << [ "A gift certificate for #{words}", "Code #{certificate.code}." ] if words
      end
      now
    end

    private

    def day(date) = date.strftime("%B %-d, %Y")

    def orders
      @patron.ticket_orders.where(status: TicketOrder::WAS_PAID).includes(:tickets, ticket_listing: :show).map do |order|
        show = order.ticket_listing.show
        sold = order.tickets.select { |ticket| Ticket::SOLD_STATUSES.include?(ticket.status) }
        used = sold.count { |ticket| ticket.checked_in_at.present? }
        tickets = sold.size == 1 ? "1 ticket" : "#{sold.size} tickets"
        used_words = if show.date_and_time > Time.current || sold.empty? then nil
        elsif used == sold.size then sold.size == 1 ? "used" : (sold.size == 2 ? "both used" : "all used")
        elsif used.zero? then "none used"
        else "#{used} used"
        end
        state = { "refunded" => "refunded", "exchanged" => "moved to another date" }[order.status]
        Row.new(title: order.ticket_listing.display_title,
                detail: [ show.date_and_time.strftime("%A, %B %-d, %Y"), [ tickets, used_words ].compact.join(", "), state ].compact.join(" · "),
                amount_cents: order.channel == "comp" ? nil : order.total_cents, at: order.paid_at || order.created_at, kind: :order, record: order)
      end
    end

    # Tickets someone transferred or gave to the patron: one row per
    # transfer, opening the order they came from. Nothing was paid for them
    # here, so there's no amount.
    def received
      @patron.ticket_transfers.includes(:ticket_order, ticket: { ticket_listing: :show }).group_by(&:token).map do |_, transfers|
        first = transfers.first
        show = first.ticket.ticket_listing.show
        live = transfers.select(&:live?)
        count = transfers.size == 1 ? "1 ticket" : "#{transfers.size} tickets"
        from = first.from_name.presence || "the buyer"
        state = live.empty? ? "taken back" : (live.size < transfers.size ? "#{transfers.size - live.size} taken back" : nil)
        Row.new(title: "#{first.gift? ? 'Was given' : 'Received'} #{count} to #{first.ticket.ticket_listing.display_title}",
                detail: [ show.date_and_time.strftime("%A, %B %-d, %Y"), "#{first.gift? ? 'A gift from' : 'Transferred by'} #{from}", state ].compact.join(" · "),
                amount_cents: nil, at: first.created_at, kind: :order, record: first.ticket_order)
      end
    end

    def memberships
      @patron.ticket_memberships.where.not(status: "pending").includes(:level).map do |membership|
        Row.new(title: "#{membership.renewed_from_id ? 'Renewed' : 'Joined'} #{membership.level.name}",
                detail: day(membership.paid_at || membership.created_at), amount_cents: membership.total_cents,
                at: membership.paid_at || membership.created_at, kind: :membership, record: membership)
      end
    end

    def holdings
      @patron.ticket_pass_holdings.where.not(status: "pending").includes(:ticket_pass).map do |holding|
        Row.new(title: "Purchased #{holding.ticket_pass.name}", detail: day(holding.paid_at || holding.created_at), amount_cents: holding.total_cents,
                at: holding.paid_at || holding.created_at, kind: :pass, record: holding)
      end
    end

    def certificates
      @patron.ticket_gift_certificates.map do |certificate|
        Row.new(title: "Received a gift certificate", detail: [ day(certificate.created_at), ("voided" if certificate.voided_at) ].compact.join(" · "),
                amount_cents: nil, at: certificate.created_at, kind: :certificate, record: certificate)
      end
    end

    def registrations
      @patron.course_registrations.where.not(paid_at: nil).includes(course_offering: :production).map do |registration|
        Row.new(title: "Registered for #{registration.course_offering.production&.name || 'a course'}", detail: day(registration.paid_at),
                amount_cents: registration.amount_cents, at: registration.paid_at, kind: :course, record: registration)
      end
    end

    def waitlists
      @patron.ticket_waitlist_entries.includes(ticket_listing: :show).map do |entry|
        Row.new(title: "Joined the waitlist for #{entry.ticket_listing.display_title}",
                detail: entry.ticket_listing.show.date_and_time.strftime("%A, %B %-d, %Y"), amount_cents: nil, at: entry.created_at, kind: nil, record: entry)
      end
    end

    def gifts
      @patron.ticket_donations.was_given.map do |gift|
        Row.new(title: "Gave to #{@patron.organization.name}", detail: [ day(gift.paid_at || gift.created_at), ("refunded" if gift.refunded_at) ].compact.join(" · "),
                amount_cents: gift.amount_cents, at: gift.paid_at || gift.created_at, kind: :gift, record: gift)
      end
    end

    def certificate_left(certificate)
      if certificate.respond_to?(:remaining_tickets) && certificate.tickets_count.to_i.positive?
        left = certificate.remaining_tickets.to_i
        left.positive? ? (left == 1 ? "1 ticket" : "#{left} tickets") : nil
      elsif certificate.remaining_cents.to_i.positive?
        format("$%.2f", certificate.remaining_cents / 100.0).sub(/\.00\z/, "")
      end
    end
  end
end
