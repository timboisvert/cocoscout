# frozen_string_literal: true

module Ticketing
  # The waitlist for a sold-out date (advanced ticketing plan §7b): joining,
  # handing out returned seats, and the sweep that passes a missed offer to
  # the next person. Notices go by email only (D6).
  #
  # Whether a date takes names, and how seats that come back are handed
  # out, are its WaitlistRules (the Box office's, a production's, or the
  # date's own): offered in order, emailed to everyone waiting at once, or
  # offered by the box office by hand.
  #
  # An offer is an ordinary checkout (TicketCheckout.start!) whose hold is
  # stretched to the offer window, so the seats are counted as taken by
  # Inventory like any other hold, and paying it settles like any sale.
  class Waitlist
    class Error < StandardError; end

    # Can people join this date's list right now? Only when it's sold out,
    # still selling, and its waitlist rules take names.
    def self.open?(listing, inventory = listing.inventory)
      WaitlistRules.for(listing).enabled? && listing.selling? && inventory.sold_out? && !listing.show.canceled
    end

    def self.join!(listing, name:, email:, phone: nil, quantity: 1, preference: "any")
      raise Error, "This date isn't taking a waitlist right now." unless open?(listing)

      entry = listing.waitlist_entries.create!(name: name, email: email, phone: phone.to_s.strip.presence, quantity: quantity.to_i.clamp(1, TicketWaitlistEntry::MAX_QUANTITY),
                                               preference: preference.presence_in(TicketWaitlistEntry::PREFERENCES.keys) || "any")
      TicketWaitlistMailer.joined(entry).deliver_later
      entry
    rescue ActiveRecord::RecordInvalid => e
      raise Error, e.record.errors.full_messages.to_sentence
    end

    # Why nobody can join right now, for the box office.
    def self.closed_words(listing)
      return "This date does not take names for a waitlist. Enable it on the date's Basic info." unless WaitlistRules.for(listing).enabled?
      return "This date still has seats for sale, so there is no line to join." if listing.selling? && !listing.show.canceled && !listing.inventory.sold_out?

      "This date isn't taking a waitlist right now."
    end

    # Another date of the same production with seats to sell, the nearest in
    # time to this one: [listing, seats left (nil with no limit)].
    def self.date_with_room(listing)
      others = TicketListing.where(organization_id: listing.organization_id, production: listing.production).where.not(id: listing.id).where.not(status: "canceled")
                            .joins(:show).where(shows: { canceled: false, date_and_time: Time.current.. }).includes(:show).to_a
      at = listing.show.date_and_time
      others.sort_by { |other| (other.show.date_and_time - at).abs }.each do |other|
        inventory = other.inventory
        return [ other, inventory.remaining ] if other.selling? && !inventory.sold_out?
      end
      nil
    end

    # What each party in the line is waiting for, in a sentence: the clock
    # on an offer, who is next, and why a big party is still waiting while
    # a smaller one behind it was offered seats. { entry id => words }
    def self.line_words(listing, entries, at: Time.current)
      together = listing.seated?
      waiting = entries.select(&:waiting?).sort_by { |entry| [ entry.position, entry.id ] }
      first = waiting.first
      first_single = waiting.find { |entry| entry.quantity == 1 }
      entries.to_h do |entry|
        seats = "#{entry.quantity} #{'seat'.pluralize(entry.quantity)}"
        words = if entry.offered?
          left = entry.offer_expires_at ? ((entry.offer_expires_at - at) / 60.0).ceil : 0
          clock = left.positive? ? "#{left} #{'minute'.pluralize(left)} left" : "the offer has run out, and the seats pass on at the next check"
          "Offered #{seats} at #{entry.offered_at&.strftime('%-l:%M %p')} · #{clock}"
        elsif entry == first
          entry.quantity == 1 ? "Next in line" : "Next in line, when #{seats} come back at once#{', side by side' if together && entry.preference == 'together'}"
        elsif entry == first_single
          "Next for a single seat"
        elsif entry.quantity == 1
          "Waiting for a seat to come back"
        else
          "Waiting for #{seats} to come back at once#{', side by side' if together && entry.preference == 'together'}"
        end
        [ entry.id, words ]
      end
    end

    def self.leave!(entry)
      return entry unless entry.live?

      entry.transaction do
        release_offer!(entry) if entry.offered?
        entry.update!(status: "removed")
      end
      entry
    end

    # Seats came back on a date: offer them to the first waiting party that
    # fits, then the next, while seats last. Each offer takes the cheapest
    # ticket type on sale that fits the party.
    #
    # That is "in order". Where everyone is emailed at once, or the box
    # office offers by hand, nobody is offered here: seats_back! says so,
    # once each time seats come back. by_hand: the box office pressed
    # "Offer free seats now", which offers in order whatever the way.
    def self.offer_returned_seats!(listing, by_hand: false)
      rules = WaitlistRules.for(listing)
      return [] unless rules.enabled? && listing.selling? && !listing.show.canceled
      return seats_back!(listing, rules) unless rules.in_order? || by_hand

      offered = []
      listing.waitlist_entries.waiting.to_a.each do |entry|
        order = offer!(entry)
        offered << entry if order
        break if listing.inventory.sold_out?
      end
      offered
    end

    # Seats are back on a date whose line is not offered them in order.
    # Everyone waiting is emailed (the first to check out has them), or the
    # box office is notified to choose. Once: again only after the date has
    # sold out and seats have come back another time.
    def self.seats_back!(listing, rules)
      if listing.inventory.sold_out?
        listing.update_columns(waitlist_told_at: nil) if listing.waitlist_told_at
        return []
      end
      waiting = listing.waitlist_entries.waiting.to_a
      return [] if listing.waitlist_told_at || waiting.empty?

      listing.update_columns(waitlist_told_at: Time.current)
      if rules.everyone?
        waiting.each { |entry| TicketWaitlistMailer.seats_back(entry).deliver_later }
      else
        left = listing.inventory.remaining
        show = listing.show
        TicketingNotifier.notify(listing.organization, :waitlist_seats, about: listing, variables: {
          show_title: listing.display_title, show_date: show.date_and_time.strftime("%A, %B %-d"), show_time: show.date_and_time.strftime("%-l:%M %p"),
          seats: (left ? ActionController::Base.helpers.pluralize(left, "seat") : "Seats"), parties: ActionController::Base.helpers.pluralize(waiting.size, "party"),
          show_url: Rails.application.routes.url_helpers.manage_ticket_listing_waitlist_url(listing, **(Rails.application.config.action_mailer.default_url_options || { host: "localhost", port: 3000 }))
        })
      end
      []
    end

    # One party's offer: a checkout held for the offer window, emailed. Nil
    # when the party doesn't fit (it keeps waiting).
    def self.offer!(entry)
      listing = entry.ticket_listing
      tier = tier_for(listing, entry.quantity, together: entry.preference == "together")
      return nil unless tier

      order = nil
      entry.with_lock do
        return nil unless entry.waiting?

        order = TicketCheckout.start!(listing: listing, quantities: { tier.id => entry.quantity }, channel: "online")
        expires = WaitlistRules.for(listing).hold.from_now
        order.update!(expires_at: expires, buyer_name: entry.name, buyer_email: entry.email, buyer_phone: entry.phone, waitlist_offer: true)
        order.ticket_purchase&.update!(expires_at: expires)
        entry.update!(status: "offered", offered_at: Time.current, offer_expires_at: expires, offer_order: order)
      end
      TicketWaitlistMailer.offer(entry).deliver_later
      order
    rescue TicketCheckout::Error
      nil
    end

    # The sweep (WaitlistOfferJob, every few minutes and on every seat-return
    # event): offers that were paid are bought; offers that lapsed are missed
    # and their seats go to the next person.
    def self.sweep!(listing = nil)
      scope = TicketWaitlistEntry.offered.includes(:offer_order, ticket_listing: { show: {}, production: :production_ticketing })
      scope = scope.where(ticket_listing_id: listing.id) if listing
      touched = Set.new
      scope.find_each do |entry|
        order = entry.offer_order
        if order&.paid?
          entry.update!(status: "bought")
        elsif order.nil? || !order.pending? || order.hold_expired?
          entry.update!(status: "missed")
          TicketWaitlistMailer.missed(entry).deliver_later
          touched << entry.ticket_listing
        end
      end
      listings = listing ? [ listing ] : touched.to_a + TicketWaitlistEntry.waiting.includes(ticket_listing: { show: {}, production: :production_ticketing }).map(&:ticket_listing).uniq
      listings.uniq.each { |l| offer_returned_seats!(l) }
    end

    # An offer's checkout was paid. Someone waiting who purchased the usual
    # way (everyone was emailed that seats are back) is off the line too.
    def self.bought!(order)
      if order.waitlist_offer?
        TicketWaitlistEntry.offered.where(offer_order_id: order.id).update_all(status: "bought", updated_at: Time.current)
      elsif order.buyer_email.present?
        TicketWaitlistEntry.where(status: "waiting", ticket_listing_id: order.ticket_listing_id, email: order.buyer_email.strip.downcase)
                           .update_all(status: "bought", offer_order_id: order.id, updated_at: Time.current)
      end
    end

    # The box office's note to everyone waiting (a nearby date opened, say):
    # the edited draft, {{first_name}} filled per person.
    def self.send_note!(entries, subject:, body:)
      entries.each do |entry|
        TicketWaitlistMailer.note(entry, subject: subject.gsub("{{first_name}}", entry.first_name.to_s), body: body.gsub("{{first_name}}", entry.first_name.to_s)).deliver_later
      end
      entries.size
    end

    # The cheapest ticket type selling online with room for the party. A
    # party that only wants seats together, on a date sold by seat, waits
    # for a type with that many side by side.
    def self.tier_for(listing, quantity, together: false)
      inventory = listing.inventory
      listing.ticket_tiers.active.reject(&:bundle?).reject(&:hidden?).select(&:selling?)
             .select { |tier| (left = inventory.remaining(tier: tier)).nil? || left >= quantity }
             .select { |tier| !together || !listing.seated? || quantity == 1 || BestAvailable.pick(listing, tier, quantity)&.together }
             .min_by(&:price_cents)
    end

    def self.release_offer!(entry)
      order = entry.offer_order
      return unless order&.pending?

      order.ticket_purchase ? order.ticket_purchase.expire! : order.update!(status: "expired", expires_at: Time.current)
    end
    private_class_method :tier_for, :release_offer!
  end
end
