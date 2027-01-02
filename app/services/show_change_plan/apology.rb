# frozen_string_literal: true

class ShowChangePlan
  # The apology step of Cancel or move this date (1.7): a gift certificate
  # for each refunded order, with the refund and never in place of it, in
  # the same email. Off until the manager enables it. Only orders refunded
  # to a card get one: a buyer whose tickets move to another date, a comp
  # holder, and a pass holder don't.
  #
  # Choices: buyers_certificate (the switch), certificate_amount,
  # certificate_good_for ("any" or "production"), certificate_expires_on
  # (emptied: never).
  class Apology
    attr_reader :change, :plan

    def initialize(change, plan)
      @change = change
      @plan = plan
    end

    # Enabled, with refunds to go with: never when tickets move instead.
    def on?
      change.on?(:buyers_certificate, default: false) && change.choice(:buyers_action) != "rebook" && count.positive? && error.nil?
    end

    def count = plan.buyers.card.size

    def amount_cents
      raw = change.choice(:certificate_amount).to_s.delete("$,").strip
      raw.empty? ? nil : (BigDecimal(raw) * 100).round.to_i
    rescue ArgumentError
      nil
    end

    def amount_words = change.choice(:certificate_amount).presence || "10.00"

    def this_production? = change.choice(:certificate_good_for) == "production"

    # The day they expire: what was entered, the box office's default when
    # nothing was yet, and nil for never (an emptied field).
    def expires_on
      raw = change.choice(:certificate_expires_on)
      return TicketGiftCertificateIssuing.default_expires_on(organization) if raw.nil?
      return nil if raw.to_s.strip.empty? || raw.to_s.strip.casecmp?("never")

      Date.parse(raw.to_s)
    rescue Date::Error
      nil
    end

    def expires_words = change.choice(:certificate_expires_on) || expires_on&.strftime("%B %-d, %Y").to_s

    # Where a show is in Washington an apology never expires, whatever day
    # was entered (TicketGiftCertificateIssuing).
    def never_expires_here? = plan.buyers.card.any? { |row| TicketGiftCertificateIssuing.washington?(row.order.ticket_listing) }

    # What's wrong with what was entered, when the switch is enabled.
    def error
      return nil unless change.on?(:buyers_certificate, default: false) && change.choice(:buyers_action) != "rebook"
      return "Enter the amount of the gift certificate each order gets." unless amount_cents.to_i.positive?

      raw = change.choice(:certificate_expires_on).to_s.strip
      return nil if raw.empty? || raw.casecmp?("never")

      date = begin
        Date.parse(raw)
      rescue Date::Error
        return "#{raw} doesn't look like a date. Enter the day the gift certificates expire, such as June 30, 2027."
      end
      date > Date.current ? nil : "The day the gift certificates expire has to be after today."
    end

    # "20 certificates, $200.00 at most. Each one says PROMOTIONAL and
    # EXPIRES DECEMBER 31, 2027 on its front."
    def summary
      cents = amount_cents.to_i
      front = [ "PROMOTIONAL", (expires_on && "EXPIRES #{expires_on.strftime('%B %-d, %Y').upcase}") ].compact.to_sentence
      "#{count} #{'certificate'.pluralize(count)}, #{BuyerWords.money(cents * count)} at most. #{count == 1 ? 'It says' : 'Each one says'} #{front} on its front. " \
        "Nothing goes in your books until one is used, and then it's a discount on that order."
    end

    # The line on the review page.
    def review_line
      "Issue #{count} gift #{'certificate'.pluralize(count)} of #{BuyerWords.money(amount_cents)}, one with each refund."
    end

    # How the certificates of the last cancellation did: "After the October
    # 30 cancellation, 41 of 72 certificates were used, and those buyers
    # spent $1,804.00 more." nil when there wasn't one.
    def last_time
      batch = organization.ticket_gift_certificate_batches.where(origin: "apology").order(created_at: :desc).first
      stats = batch && TicketGiftCertificateBatchStats.for(batch)
      return nil unless stats && stats.issued.positive?

      day = batch.created_at.strftime("%B %-d")
      return "After the #{day} cancellation, none of the #{stats.issued} #{'certificate'.pluralize(stats.issued)} #{stats.issued == 1 ? 'has' : 'have'} been used yet." if stats.used.zero?

      "After the #{day} cancellation, #{stats.used} of #{stats.issued} #{'certificate'.pluralize(stats.issued)} #{stats.used == 1 ? 'was' : 'were'} used, " \
        "and #{stats.used == 1 ? 'that buyer' : 'those buyers'} spent #{BuyerWords.money(stats.spent_cents)} more."
    end

    # Issues one order's certificate, making the cancellation's batch the
    # first time. Returns the certificate.
    def issue!(order, by:)
      @batch ||= TicketGiftCertificateIssuing.apology_batch!(organization: organization, listing: order.ticket_listing, quantity: count,
                                                             amount_cents: amount_cents, expires_on: expires_on, issued_by: by)
      TicketGiftCertificateIssuing.issue_apology!(order, batch: @batch, amount_cents: amount_cents, expires_on: expires_on,
                                                         this_production: this_production?, issued_by: by)
    end

    # The batch says how many were really issued: a refund that didn't go
    # through gets no certificate.
    def finish!
      return unless @batch

      issued = @batch.certificates.count
      issued.zero? ? @batch.destroy : @batch.update!(quantity: issued)
    end

    private

    def organization = change.organization
  end
end
