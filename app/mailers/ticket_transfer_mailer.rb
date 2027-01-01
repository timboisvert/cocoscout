# frozen_string_literal: true

# The emails about transferred tickets (1.7 plan §6), from
# TicketTransferTemplates: to whoever received them (the tickets arriving,
# a reminder, the date moving or being canceled, the tickets no longer
# working) and to the buyer (a ticket taken back is theirs again). Each is
# about everything one person holds under one page (TicketTransfer#token),
# so a gift of four tickets is one email. Sent as the organization, like
# every email with tickets in it.
class TicketTransferMailer < ApplicationMailer
  helper TicketingHelper

  skip_before_action :attach_logo

  # The tickets arriving: transferred by the buyer or a manager, or a gift.
  def received(transfer_ids)
    load_transfers(transfer_ids)
    return if @tickets.empty?

    @note = @transfer.note
    @show_price = @transfer.gift? && !@transfer.hide_price
    deliver_to_holder(@transfer.gift? ? TicketTransferTemplates::GIFT : TicketTransferTemplates::RECEIVED, tickets: true)
  end

  # Before the show, as the buyer's reminder: the time, the place, the codes.
  def reminder(transfer_ids)
    load_transfers(transfer_ids)
    return if @tickets.empty?

    deliver_to_holder(TicketTransferTemplates::REMINDER, tickets: true,
                      extra: { when: TicketOrderMailer.when_words(@listing.show.date_and_time) })
  end

  # The date has a new day or time (or the tickets moved to another date).
  def date_changed(transfer_ids)
    load_transfers(transfer_ids)
    return if @tickets.empty?

    deliver_to_holder(TicketTransferTemplates::DATE_CHANGED, tickets: true)
  end

  # The date as the holder knew it (variables), since the show may have moved on.
  def date_canceled(transfer_ids)
    load_transfers(transfer_ids, gone: true)
    deliver_to_holder(TicketTransferTemplates::DATE_CANCELED, tickets: false)
  end

  # reason: "stopped" (refunded or canceled), or "taken_back" (a manager
  # moved the ticket back to the buyer).
  def stopped(transfer_ids, reason = "stopped")
    load_transfers(transfer_ids, gone: true)
    deliver_to_holder(reason == "taken_back" ? TicketTransferTemplates::TAKEN_BACK : TicketTransferTemplates::STOPPED, tickets: false)
  end

  # To the buyer: the ticket a manager took back is theirs again.
  def returned(transfer_id)
    load_transfers([ transfer_id ], gone: true)
    words = render_words(TicketTransferTemplates::RETURNED, variables.merge(first_name: first_name(@order.buyer_name)))
    @body_html = words[:body_html]
    mail_as_organization(@transfer.from_email, words[:subject], template_name: "words")
  end

  private

  # gone: the tickets may no longer be held (a notice that they stopped
  # working), so the words come from the transfer and the ticket as it was.
  def load_transfers(ids, gone: false)
    transfers = TicketTransfer.where(id: ids).includes(:ticket_order, ticket: { ticket_listing: [ :organization, :show ] },
                                                       held_tickets: [ :ticket_tier, :ticket_pass, :bundle_tier, { ticket_listing: [ :organization, { show: %i[location location_space] } ] } ])
                              .order(:id).to_a
    @transfers = transfers
    @transfer = transfers.first
    @order = @transfer.ticket_order
    @organization = @transfer.organization
    @tickets = gone ? [] : transfers.filter_map { |transfer| transfer.live? ? transfer.current_ticket : nil }
    @count = gone ? transfers.size : @tickets.size
    @listing = (@tickets.first || @transfer.held_tickets.first || @transfer.ticket).ticket_listing
    @tickets_url = tickets_transferred_url(token: @transfer.token)
  end

  def variables
    show = @listing.show
    # A date that was canceled or moved away reads as the holder knew it.
    starts = @tickets.any? || @transfer.notified_starts_at.nil? ? show.date_and_time : @transfer.notified_starts_at
    helpers = ActionController::Base.helpers
    {
      first_name: first_name(@transfer.to_name),
      from_name: @transfer.from_name.presence || "The buyer",
      to_name: @transfer.to_name,
      organization_name: @organization.name,
      show_title: @listing.display_title,
      show_date: starts.strftime("%A, %B %-d"),
      show_time: starts.strftime("%-l:%M %p"),
      venue: [ show.location&.name, show.room_name ].compact.uniq.join(", "),
      ticket_count: helpers.pluralize(@count, "ticket"),
      ticket_words: @count == 1 ? "a ticket" : "#{@count} tickets",
      ticket_this: @count == 1 ? "this ticket" : "these tickets",
      ticket_verb: @count == 1 ? "is" : "are",
      work_verb: @count == 1 ? "works" : "work",
      note: @transfer.note.to_s,
      tickets_url: @tickets_url,
      order_url: tickets_order_url(token: @order.token)
    }
  end

  def first_name(name) = name.to_s.split.first.presence || "there"

  def deliver_to_holder(key, tickets:, extra: {})
    words = render_words(key, variables.merge(extra))
    @body_html = words[:body_html]
    if tickets
      @when_where = TicketOrderMailer.when_where(@listing)
      @tickets.each do |ticket|
        png = RQRCode::QRCode.new(tickets_ticket_url(code: ticket.code)).as_png(size: 360, border_modules: 2)
        attachments.inline["ticket-#{ticket.id}.png"] = png.to_s
      end
      if TicketingProfile.for(@organization).attach_pdf_tickets?
        pdf = TicketPdf.new(@tickets.map(&:ticket_order).uniq, only: @tickets.map(&:id))
        attachments["tickets.pdf"] = { mime_type: "application/pdf", content: pdf.render } if pdf.tickets?
      end
    end
    mail_as_organization(@transfer.to_email, words[:subject], template_name: tickets ? "tickets" : "words")
  end

  def render_words(key, values)
    { subject: ContentTemplateService.render_subject(key, values),
      body_html: ContentTemplateService.render_body(key, values.transform_values { |value| ERB::Util.html_escape(value.to_s) }) }
  end

  def mail_as_organization(to, subject, **options)
    @storefront_organization = @organization
    mail(to: to, subject: subject, from: email_address_with_name("info@cocoscout.com", "#{@organization.name} via CocoScout"),
         reply_to: TicketingProfile.for(@organization).support_email.presence, **options)
  end
end
