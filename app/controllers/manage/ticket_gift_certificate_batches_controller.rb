# frozen_string_literal: true

require "csv"

module Manage
  # A batch of gift certificates (TicketGiftCertificateBatch, the 1.7 plan,
  # section 4): issued from the Issue a batch window on Gift certificates,
  # then a page of its own with how many were used, what holders spent
  # beyond them, and who came back; a sheet of eight to print; the list of
  # codes as a spreadsheet; and voiding the ones still out.
  class TicketGiftCertificateBatchesController < Manage::TicketingBaseController
    include Manage::GiftCertificateParams

    before_action :set_batch, except: :create

    def create
      batch = TicketGiftCertificateIssuing.issue_batch!(
        organization: Current.organization, name: params[:name], quantity: params[:quantity].to_i, issued_by: Current.user,
        delivery: params[:delivery].presence_in(TicketGiftCertificateBatch::DELIVERIES.keys) || "sheet",
        people: people_from(params[:people_file], params[:people]), **worth_params, expires_on: expires_on_param, good_for: good_for_rows!
      )
      redirect_to manage_ticket_gift_certificate_batch_path(batch), notice: issued_notice(batch)
    rescue TicketGiftCertificateIssuing::Error, GiftCertificateParams::Invalid => e
      redirect_to manage_ticket_gift_certificates_path, alert: e.message
    end

    def show
      @stats = TicketGiftCertificateBatchStats.for(@batch)
      @certificates = @batch.certificates.includes(scopes: :production).order(:id).to_a
      @orders = TicketGiftCertificateRedemption.where(ticket_gift_certificate_id: @certificates.map(&:id), status: "redeemed")
                                               .includes(:ticket_order).group_by(&:ticket_gift_certificate_id)
                                               .transform_values { |rows| rows.filter_map(&:ticket_order).uniq }
    end

    # Eight to a page, cut on the lines, each with its own code.
    def print
      @certificates = @batch.certificates.live.order(:id).to_a
      @profile = TicketingProfile.for(Current.organization)
      render layout: "print"
    end

    # A spreadsheet for a PTA or a sponsor to hand out.
    def codes
      box_office = helpers.short_link_url(code: ShortLink.canonical_for!(TicketingProfile.for(Current.organization)).code)
      csv = CSV.generate do |rows|
        rows << [ "Code", "Worth", "Good for", "Expires", "Use it at", "Status" ]
        @batch.certificates.order(:id).each do |certificate|
          rows << [ certificate.code, certificate.worth_words, certificate.good_for_words,
                    certificate.expires_on ? certificate.expires_on.strftime("%B %-d, %Y") : "Never", box_office, certificate.status_words ]
        end
      end
      send_data csv, filename: "gift-certificates-#{@batch.name.parameterize.presence || @batch.id}.csv", type: "text/csv"
    end

    # Voids every certificate of the batch that's still out. The ones
    # already used keep what they did.
    def void
      out = @batch.certificates.live.select(&:usable?)
      out.each { |certificate| certificate.update!(voided_at: Time.current, voided_by: Current.user) }
      redirect_to manage_ticket_gift_certificate_batch_path(@batch), status: :see_other,
                                                                     notice: "#{helpers.pluralize(out.size, 'certificate')} voided. #{out.size == 1 ? 'It no longer works' : 'They no longer work'} at checkout."
    end

    private

    def set_batch
      @batch = Current.organization.ticket_gift_certificate_batches.find(params[:id])
    end

    def issued_notice(batch)
      count = helpers.pluralize(batch.quantity, "certificate")
      case batch.delivery
      when "email" then "#{count} issued. An email is on its way to each person."
      when "codes" then "#{count} issued. Download the codes from this page."
      else "#{count} issued. Print the sheet from this page."
      end
    end

    # The list for "An email to each person": an uploaded spreadsheet, or
    # lines typed in, each a name and an email address in either order.
    def people_from(file, typed)
      text = file.respond_to?(:read) ? file.read.to_s.force_encoding("UTF-8").scrub : typed.to_s
      text.delete_prefix("\uFEFF").lines.filter_map do |line|
        cells = line.split(/[,;\t]/).map { |cell| cell.strip.delete('"') }.reject(&:blank?)
        email = cells.find { |cell| cell.match?(URI::MailTo::EMAIL_REGEXP) }
        next unless email

        { name: (cells - [ email ]).join(" ").presence, email: email.downcase }
      end
    end
  end
end
