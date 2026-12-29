# frozen_string_literal: true

module Manage
  # A date's waitlist (advanced ticketing plan §7b): who's waiting and in
  # what order, offers out and how they went, take someone off, offer now by
  # hand, and a note to everyone waiting (seen before it goes).
  class TicketWaitlistsController < Manage::TicketingBaseController
    before_action :set_listing

    def show
      @entries = @listing.waitlist_entries.order(:position, :id).includes(:offer_order).to_a
      @waiting = @entries.select(&:waiting?)
      @offered = @entries.select(&:offered?)
      @done = @entries.reject(&:live?).sort_by(&:updated_at).reverse.first(50)
      @purchased = @entries.select { |entry| entry.status == "bought" }
      @purchased_cents = @purchased.sum { |entry| entry.offer_order&.subtotal_cents.to_i }
      @missed = @entries.count { |entry| entry.status == "missed" }
      @words = Ticketing::Waitlist.line_words(@listing, @waiting + @offered)
      @sold_out = @listing.inventory.sold_out?
      @open = Ticketing::Waitlist.open?(@listing)
      @rules = WaitlistRules.for(@listing)
      @other = Ticketing::Waitlist.date_with_room(@listing)
      show = @listing.show
      message = if @other
        other, left = @other
        "#{@listing.display_title} on #{other.show.date_and_time.strftime('%A, %B %-d at %-l:%M %p')} #{left ? "has #{helpers.pluralize(left, 'seat')} left" : 'still has seats'}: " \
          "#{tickets_event_url(org: TicketingProfile.for(Current.organization).slug, event: other.slug)}"
      end
      @draft = ContentTemplateService.render("ticket_waitlist_note",
                                             { first_name: "{{first_name}}", organization_name: Current.organization.name, show_title: @listing.display_title,
                                               show_date: show.date_and_time.strftime("%A, %B %-d"), message: message.to_s })
    end

    # The box office adds someone who phoned or came by: the end of the
    # line, and the same email a buyer gets with their place.
    def create
      return redirect_to(manage_ticket_listing_waitlist_path(@listing), alert: Ticketing::Waitlist.closed_words(@listing)) unless Ticketing::Waitlist.open?(@listing)

      entry = Ticketing::Waitlist.join!(@listing, name: params[:name], email: params[:email], phone: params[:phone], quantity: params[:quantity], preference: params[:preference])
      redirect_to manage_ticket_listing_waitlist_path(@listing), notice: "#{entry.name} is on the line, and #{entry.email} was emailed their place."
    rescue Ticketing::Waitlist::Error => e
      redirect_to manage_ticket_listing_waitlist_path(@listing), alert: e.message
    end

    # The edited draft to the ticked people, {{first_name}} filled per person.
    def send_note
      entries = @listing.waitlist_entries.live.where(id: Array(params[:person_ids]).map(&:to_i))
      return redirect_to(manage_ticket_listing_waitlist_path(@listing), alert: "Choose at least one person.") if entries.empty?
      return redirect_to(manage_ticket_listing_waitlist_path(@listing), alert: "Write a subject and a message.") if params[:subject].blank? || params[:body].blank?

      count = Ticketing::Waitlist.send_note!(entries.to_a, subject: params[:subject].to_s.squish, body: params[:body].to_s.strip)
      redirect_to manage_ticket_listing_waitlist_path(@listing), notice: "Sent to #{helpers.pluralize(count, 'person')} in the line."
    end

    # Offer whatever seats are free right now, without waiting for the sweep.
    def offer
      offered = Ticketing::Waitlist.offer_returned_seats!(@listing, by_hand: true)
      notice = offered.any? ? "Offered seats to #{offered.map(&:name).to_sentence}; they have #{WaitlistRules.for(@listing).hold_words}." : "No seats are free for anyone waiting right now."
      redirect_to manage_ticket_listing_waitlist_path(@listing), notice: notice
    end

    # Seats offered to the one party the box office chose.
    def offer_one
      entry = @listing.waitlist_entries.find_by!(token: params[:entry_id])
      if Ticketing::Waitlist.offer!(entry)
        redirect_to manage_ticket_listing_waitlist_path(@listing), notice: "Offered #{helpers.pluralize(entry.quantity, 'seat')} to #{entry.name}; they have #{WaitlistRules.for(@listing).hold_words}.", status: :see_other
      else
        redirect_to manage_ticket_listing_waitlist_path(@listing), alert: "No #{'seat'.pluralize(entry.quantity)} #{entry.quantity == 1 ? 'is' : 'are'} free for #{entry.name}'s party of #{entry.quantity} right now.", status: :see_other
      end
    end

    def destroy
      entry = @listing.waitlist_entries.find_by!(token: params[:entry_id]) # entries go by token (to_param)
      Ticketing::Waitlist.leave!(entry)
      redirect_to manage_ticket_listing_waitlist_path(@listing), notice: "#{entry.name} is off the line."
    end

    private

    def set_listing
      @listing = Current.organization.ticket_listings.includes(:production, show: :location).find(params[:id])
    end
  end
end
