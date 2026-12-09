# frozen_string_literal: true

module Ticketing
  # Seats held on every date of a production (ProductionSeatHold): each
  # coming date that sells on the hold's chart gets a TicketSeatHold of the
  # seats still free there, owned by the standing hold, let go by itself
  # before the show when the hold says so. A date is given its hold once: a
  # hold let go by hand on one date stays let go.
  class StandingHolds
    def self.apply!(setup)
      holds = setup.standing_holds.to_a
      return if holds.empty?

      listings = setup.production.ticket_listings.where.not(status: "canceled").joins(:show).where("shows.date_and_time > ?", Time.current).includes(:show).to_a
      listings.select(&:seated?).each do |listing|
        chart_id = listing.effective_seat_chart&.id
        holds.each { |hold| place!(hold, listing) if hold.seat_chart_id == chart_id }
      end
    end

    def self.place!(hold, listing)
      return if TicketSeatHold.where(ticket_listing_id: listing.id, owner: hold).exists?

      release_at = release_at(hold, listing)
      return if release_at && release_at <= Time.current

      seating = Seating.new(listing)
      ids = hold.seat_ids.select { |id| seating.seats.key?(id) && !seating.taken?(id) }
      return if ids.empty?

      TicketSeatHold.transaction do
        date_hold = listing.seat_holds.create!(organization: hold.organization, name: hold.name, kind: hold.kind, owner: hold, release_at: release_at, created_by: hold.created_by)
        ids.each { |id| date_hold.hold_seats.create!(ticket_listing: listing, seat_id: id) }
      end
    end

    def self.release_at(hold, listing)
      hold.release_hours_before ? listing.show.date_and_time - hold.release_hours_before.hours : nil
    end

    # Its name or when it lets go changed: the dates still holding follow.
    def self.refresh!(hold)
      TicketSeatHold.live.where(owner: hold).includes(ticket_listing: :show).find_each do |date_hold|
        date_hold.update!(name: hold.name, kind: hold.kind, release_at: release_at(hold, date_hold.ticket_listing))
      end
    end

    # Let go on every date, and no longer held on new ones. Returns the
    # dates that had seats to give back.
    def self.let_go!(hold)
      listings = []
      TicketSeatHold.live.where(owner: hold).includes(:ticket_listing).find_each do |date_hold|
        date_hold.release!
        listings << date_hold.ticket_listing
      end
      hold.destroy!
      listings
    end
  end
end
