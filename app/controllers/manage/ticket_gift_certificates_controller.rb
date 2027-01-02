# frozen_string_literal: true

module Manage
  # Gift certificates (TicketGiftCertificate): the organization's list, and
  # issuing one — a value, who it's for, what it's good for — whose code the
  # manager hands over or we email. Each has its own page: print it, or send
  # it to someone later (their name and email, the email seen before it
  # goes; Tim, 2026-10-30). Void stops a code that got out. Buyers spend them
  # on the checkout page (TicketGiftCertificates). Issuing one, or later on its
  # page, says whether it was paid for, and Books records it (2026-12-13).
  #
  # 1.7: a certificate is something the organization issues, and nobody pays
  # for it, so issuing no longer asks; it asks what it's worth (an amount or
  # tickets) and when it expires. Batches have a controller of their own
  # (TicketGiftCertificateBatchesController) and sit in this list. What was
  # paid stays on the page of one that was sold before 1.7.
  class TicketGiftCertificatesController < Manage::TicketingBaseController
    include Manage::GiftCertificateParams

    before_action :set_certificate, only: %i[show print send_preview send_to void record_paid]

    def index
      certificates = Current.organization.ticket_gift_certificates
      # One at a time here; a batch's certificates are on the batch's page.
      @certificates = certificates.where(ticket_gift_certificate_batch_id: nil).includes(:issued_by, :voided_by, scopes: :production)
                                  .order(created_at: :desc).to_a
      @batches = Current.organization.ticket_gift_certificate_batches.includes(:issued_by, certificates: { scopes: :production })
                        .order(created_at: :desc).to_a
      @batch_stats = TicketGiftCertificateBatchStats.for_many(@batches)
      live = certificates.live
      @counts = { issued: live.count, out: live.usable.count }
      @counts[:used] = live.where("remaining_cents < amount_cents OR remaining_tickets < tickets_count").count
      @issued = certificates.find_by(id: params[:issued]) if params[:issued].present?
      @spent_orders = spent_orders(@certificates)
      # What "Only these" can choose from: productions with dates still to come.
      @scope_productions = upcoming_listings.select(&:production).group_by(&:production).sort_by { |production, _| production.name.downcase }
      @default_expires_on = TicketGiftCertificateIssuing.default_expires_on(Current.organization)
    end

    def create
      recipient = params.fetch(:ticket_gift_certificate, {}).permit(:recipient_name, :recipient_email, :note)
      certificate = TicketGiftCertificateIssuing.issue!(
        organization: Current.organization, issued_by: Current.user, **worth_params, expires_on: expires_on_param, good_for: good_for_rows!,
        recipient: { name: recipient[:recipient_name], email: recipient[:recipient_email] }, note: recipient[:note],
        email: params[:email_it] == "1"
      )
      emailed = params[:email_it] == "1" && certificate.recipient_email.present?
      redirect_to manage_ticket_gift_certificates_path(issued: certificate.id, emailed: (1 if emailed))
    rescue TicketGiftCertificateIssuing::Error, GiftCertificateParams::Invalid => e
      redirect_to manage_ticket_gift_certificates_path, alert: e.message
    end

    def show
      @orders = TicketGiftCertificateRedemption.where(ticket_gift_certificate: @certificate, status: "redeemed")
                                               .includes(:ticket_order).filter_map(&:ticket_order).uniq
    end

    # The certificate on paper, to hand over or mail.
    def print
      @profile = TicketingProfile.for(Current.organization)
      render layout: "print"
    end

    # Send it to someone: the email as it will arrive, to that name and
    # address, before anything is sent. A GET, so the preview renders
    # (Turbo drops a 200 answer to a POST).
    def send_preview
      @recipient_name = params[:recipient_name].to_s.strip
      @recipient_email = params[:recipient_email].to_s.strip.downcase
      error = send_error(@recipient_name, @recipient_email)
      return redirect_to(manage_ticket_gift_certificate_path(@certificate), alert: error) if error

      # Who it's for, in memory only, so the greeting reads right; nothing
      # changes until Send.
      @certificate.recipient_name = @recipient_name
      @email = TicketGiftCertificateMailer.rendered(@certificate)
    end

    # The certificate is now this person's: their name and email on it, and
    # the email on its way.
    def send_to
      name = params[:recipient_name].to_s.strip
      email = params[:recipient_email].to_s.strip.downcase
      error = send_error(name, email)
      return redirect_to(manage_ticket_gift_certificate_path(@certificate), alert: error) if error

      @certificate.assign_recipient(name: name, email: email).save!
      TicketGiftCertificateEmailJob.perform_later(@certificate.id)
      redirect_to manage_ticket_gift_certificate_path(@certificate), notice: "Sending #{@certificate.code} to #{name} at #{email}."
    end

    # What was paid for it, recorded or changed on its page: only for one
    # that was sold before 1.7 (money owed). Nobody pays for one issued now.
    def record_paid
      if @certificate.promotional?
        return redirect_to(manage_ticket_gift_certificate_path(@certificate), status: :see_other,
                                                                               alert: "Nobody pays for a gift certificate, so there's nothing to record.")
      end

      paid = paid_attributes(on: paid_on_param || @certificate.created_at.to_date)
      paid = "Choose whether it was paid for." if paid == {}
      return redirect_to(manage_ticket_gift_certificate_path(@certificate), alert: paid, status: :see_other) if paid.is_a?(String)

      if @certificate.update(paid)
        redirect_to manage_ticket_gift_certificate_path(@certificate), notice: "Recorded what was paid for #{@certificate.code}.", status: :see_other
      else
        redirect_to manage_ticket_gift_certificate_path(@certificate), alert: @certificate.errors.full_messages.to_sentence, status: :see_other
      end
    end

    # A voided code stops working at checkout. Money already held by a
    # checkout in progress still settles; what's left is gone.
    def void
      @certificate.update!(voided_at: Time.current, voided_by: Current.user) unless @certificate.voided?
      redirect_to (@certificate.batch ? manage_ticket_gift_certificate_batch_path(@certificate.batch) : manage_ticket_gift_certificates_path), notice: "#{@certificate.code} is voided. It no longer works at checkout."
    end

    private

    def send_error(name, email)
      return "#{@certificate.code} is voided, so there's nothing to send." if @certificate.voided?
      return "#{@certificate.code} is used up, so there's nothing left to send." if @certificate.spent?
      return "Add the name of the person it's for." if name.blank?
      return "Add an email address to send it to." if email.blank?
      return "#{email} doesn't look like an email address." unless email.match?(URI::MailTo::EMAIL_REGEXP)

      nil
    end

    def set_certificate
      @certificate = Current.organization.ticket_gift_certificates.find(params[:id])
    end

    # "Was it paid for?": no is given away; yes is what was paid, typed as
    # dollars, into the bank or the door cash. Nothing chosen is nothing
    # recorded ({}); a String is what's wrong with the answer.
    def paid_attributes(on:)
      case params[:paid_for]
      when "no" then { paid_cents: 0, paid_into: nil, paid_on: on }
      when "yes"
        cents = dollars_to_cents(params[:paid_amount])
        return "Enter what was paid for it, or choose that it was given away." unless cents&.positive?

        { paid_cents: cents, paid_into: params[:paid_into].presence_in(TicketGiftCertificate::PAID_INTO.keys) || "bank", paid_on: on }
      else {}
      end
    end

    def paid_on_param
      Date.iso8601(params[:paid_on].to_s)
    rescue Date::Error
      nil
    end

    # The orders each spent certificate paid for, for the list.
    def spent_orders(certificates)
      TicketGiftCertificateRedemption.where(ticket_gift_certificate_id: certificates.map(&:id), status: "redeemed")
                                     .includes(:ticket_order).group_by(&:ticket_gift_certificate_id)
                                     .transform_values { |rows| rows.filter_map(&:ticket_order) }
    end
  end
end
