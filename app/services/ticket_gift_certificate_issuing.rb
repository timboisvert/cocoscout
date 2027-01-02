# frozen_string_literal: true

# Every way a gift certificate is issued (the 1.7 plan, section 4), and the
# one place each is made (issue!): by hand, a batch, an apology with a
# refund, a membership's perk, and a donor's thank-you. All of them are
# promotional: nobody pays, and nothing goes in Books until one is used.
#
# When they expire (the plan's "What the law asks"):
#   - by hand and in a batch: the box office's default (one year, or
#     never), changed when issuing;
#   - an apology: the date chosen with it, and never where the show is in
#     Washington, where only an award, a loyalty certificate, or one donated
#     to a charity may expire;
#   - a perk or a thank-you: never. It comes with a paid membership or a
#     donation, so it may not count as given for nothing.
class TicketGiftCertificateIssuing
  class Error < StandardError; end

  EXPIRY_CHOICES = { "one_year" => "One year after it's issued", "never" => "Never" }.freeze

  # The box office's default expiry for one issued today: a date, or nil
  # for never.
  def self.default_expires_on(organization, on: Date.current)
    TicketingProfile.for(organization).gift_certificate_expiry == "never" ? nil : on + 1.year
  end

  # One certificate. Give amount_cents or tickets, never both.
  # good_for: [] for any show, or rows of { production_id:, ticket_listing_id: }.
  # recipient: { name:, email: } (saved by TicketGiftCertificate#assign_recipient).
  def self.issue!(organization:, amount_cents: nil, tickets: nil, expires_on: nil, good_for: [], recipient: {}, note: nil,
                  origin: "issued", source: nil, batch: nil, issued_by: nil, stated_value_cents: nil, email: false)
    raise Error, "Enter what it's worth: an amount, or a number of tickets." unless amount_cents.to_i.positive? ^ tickets.to_i.positive?

    certificate = organization.ticket_gift_certificates.new(
      promotional: true, origin: origin, source: source, batch: batch, issued_by: issued_by, note: note.presence,
      amount_cents: tickets.to_i.positive? ? 0 : amount_cents.to_i, tickets_count: (tickets.to_i if tickets.to_i.positive?),
      expires_on: expires_on, scope: good_for.any? ? "some" : "any", stated_value_cents: stated_value_cents
    )
    certificate.assign_recipient(name: recipient[:name], email: recipient[:email])
    TicketGiftCertificate.transaction do
      certificate.save!
      good_for.each { |row| certificate.scopes.create!(row) }
    end
    TicketGiftCertificateEmailJob.perform_later(certificate.id) if email && certificate.recipient_email.present?
    certificate
  rescue ActiveRecord::RecordInvalid => e
    raise Error, e.record.errors.full_messages.to_sentence
  end

  # A batch: quantity certificates, each worth the same, good for the same
  # shows, expiring the same day. delivery "email" takes people, a list of
  # { name:, email: }, and issues one for each of them.
  def self.issue_batch!(organization:, name:, quantity: nil, amount_cents: nil, tickets: nil, expires_on: nil, good_for: [],
                        delivery: "sheet", people: [], issued_by: nil)
    people = people.select { |person| person[:email].to_s.match?(URI::MailTo::EMAIL_REGEXP) }.uniq { |person| person[:email].to_s.downcase } if delivery == "email"
    quantity = people.size if delivery == "email"
    raise Error, "Add a list with at least one email address." if delivery == "email" && people.empty?
    raise Error, "Enter how many certificates to issue, from 1 to #{TicketGiftCertificateBatch::MOST}." unless quantity.to_i.between?(1, TicketGiftCertificateBatch::MOST)
    raise Error, "Enter what each one is worth: an amount, or a number of tickets." unless amount_cents.to_i.positive? ^ tickets.to_i.positive?

    batch = nil
    TicketGiftCertificateBatch.transaction do
      batch = organization.ticket_gift_certificate_batches.create!(
        name: name.to_s.strip, quantity: quantity.to_i, delivery: delivery, issued_by: issued_by, expires_on: expires_on,
        amount_cents: tickets.to_i.positive? ? 0 : amount_cents.to_i, tickets_count: (tickets.to_i if tickets.to_i.positive?)
      )
      quantity.to_i.times do |index|
        issue!(organization: organization, amount_cents: amount_cents, tickets: tickets, expires_on: expires_on, good_for: good_for,
               recipient: delivery == "email" ? people[index] : {}, origin: "batch", batch: batch, issued_by: issued_by)
      end
    end
    batch.certificates.pluck(:id).each { |id| TicketGiftCertificateEmailJob.perform_later(id) } if delivery == "email"
    batch
  rescue ActiveRecord::RecordInvalid => e
    raise Error, e.record.errors.full_messages.to_sentence
  end

  # An apology for one order of a canceled date, with its refund and never
  # in place of it. One per order, however often it's called. batch: the
  # cancellation's batch (apology_batch!).
  def self.issue_apology!(order, batch:, amount_cents:, expires_on:, this_production: false, issued_by: nil)
    existing = TicketGiftCertificate.find_by(source: order, origin: "apology")
    return existing if existing

    listing = order.ticket_listing
    issue!(organization: order.organization, amount_cents: amount_cents, origin: "apology", source: order, batch: batch, issued_by: issued_by,
           expires_on: washington?(listing) ? nil : expires_on,
           good_for: this_production && listing.production_id ? [ { production_id: listing.production_id } ] : [],
           recipient: { name: order.buyer_name, email: order.buyer_email }, note: "Apology: #{listing.display_title}")
  end

  def self.apology_batch!(organization:, listing:, quantity:, amount_cents:, expires_on:, issued_by: nil)
    day = listing.show.date_and_time.strftime("%B %-d")
    organization.ticket_gift_certificate_batches.create!(
      name: "Apology: #{listing.display_title}, #{day}", origin: "apology", delivery: "email", ticket_listing: listing,
      quantity: [ quantity.to_i, 1 ].max, amount_cents: amount_cents, expires_on: washington?(listing) ? nil : expires_on, issued_by: issued_by
    )
  end

  # A membership's perk (1.7, section 7): a certificate on joining and on
  # each renewal, or tickets to bring a friend. One per membership and kind
  # (a renewal is a membership of its own), however often it's called. It
  # never expires. Waits for the member by their email
  # (TicketGiftCertificates.waiting_for) and is emailed when email: true.
  def self.issue_for_membership!(membership, amount_cents: nil, tickets: nil, email: true)
    kind = tickets.to_i.positive? ? "tickets" : "amount"
    existing = TicketGiftCertificate.where(source: membership, origin: "membership").detect { |c| (c.in_tickets? ? "tickets" : "amount") == kind }
    return existing if existing

    level = membership.try(:level)
    issue!(organization: membership.organization, amount_cents: amount_cents, tickets: tickets, origin: "membership", source: membership,
           expires_on: nil, recipient: { name: membership.holder_name, email: membership.holder_email },
           note: [ "Member perk", level&.name ].compact.join(": "), email: email)
  end

  # A donor's thank-you, by the size of the donation (DonationThanks). One
  # per donation. It never expires, and its value is stated on the receipt.
  def self.issue_for_donation!(donation, thank_you, stated_value_cents:)
    existing = TicketGiftCertificate.find_by(source: donation, origin: "donation")
    return existing if existing

    issue!(organization: donation.organization, amount_cents: thank_you.amount_cents, tickets: thank_you.tickets_count,
           origin: "donation", source: donation, expires_on: nil, stated_value_cents: stated_value_cents,
           recipient: { name: donation.donor_name, email: donation.donor_email }, note: "Thank-you for a donation", email: true)
  end

  # What tickets are worth today, for a receipt: the dearest ticket on sale
  # for a date still to come, so the part of a donation that's deductible
  # is never overstated. With nothing on sale, the dearest ticket of the
  # last year stands in.
  def self.ticket_value_cents(organization, count)
    tiers = TicketTier.joins(ticket_listing: :show).where(ticket_listings: { organization_id: organization.id }).where(shows: { canceled: false })
    dearest = tiers.where(ticket_listings: { status: "on_sale" }).where("shows.date_and_time > ?", Time.current).maximum(:price_cents) ||
              tiers.where("shows.date_and_time > ?", 1.year.ago).maximum(:price_cents)
    dearest.to_i * count.to_i
  end

  def self.washington?(listing)
    listing&.show&.location&.state.to_s.strip.downcase.in?(%w[wa washington])
  end
end
