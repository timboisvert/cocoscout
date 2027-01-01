# frozen_string_literal: true

# Patrons (the 1.7 plan's §3): the one door in. Patrons.attach! finds or
# makes the patron for an email at an organization; attach_record! does it
# for a record that holds a buyer's details and sets its patron_id.
#
# Patrons are for organizations on Pro that use Ticketing (Tim, 2026-12-31),
# and nothing of them is in Courses. Where an organization does use
# Ticketing, a patron's course registrations show in the patron's history.
module Patrons
  # Each record that holds a buyer's details: where the email, name, and
  # phone are, and which rows count (never a checkout that wasn't paid).
  Source = Data.define(:model, :email, :name, :phone, :counted, :origin)

  SOURCES = [
    Source.new(model: "TicketOrder", email: :buyer_email, name: :buyer_name, phone: :buyer_phone, origin: "purchase",
               counted: ->(scope) { scope.where(status: TicketOrder::WAS_PAID) }),
    Source.new(model: "TicketMembership", email: :holder_email, name: :holder_name, phone: nil, origin: "purchase",
               counted: ->(scope) { scope.where.not(status: "pending") }),
    Source.new(model: "TicketSubscription", email: :buyer_email, name: :buyer_name, phone: nil, origin: "purchase",
               counted: ->(scope) { scope.where.not(status: "pending") }),
    Source.new(model: "TicketDonation", email: :donor_email, name: :donor_name, phone: nil, origin: "donation",
               counted: ->(scope) { scope.where(status: %w[paid refunded]) }),
    Source.new(model: "TicketPassHolding", email: :holder_email, name: :holder_name, phone: nil, origin: "purchase",
               counted: ->(scope) { scope.where.not(status: "pending") }),
    Source.new(model: "TicketGiftCertificate", email: :recipient_email, name: :recipient_name, phone: nil, origin: "received",
               counted: ->(scope) { scope }),
    Source.new(model: "TicketWaitlistEntry", email: :email, name: :name, phone: :phone, origin: "purchase",
               counted: ->(scope) { scope }),
    Source.new(model: "TicketGroupBooking", email: :contact_email, name: :contact_name, phone: :contact_phone, origin: "purchase",
               counted: ->(scope) { scope.where.not(status: "canceled") }),
    Source.new(model: "CourseRegistration", email: nil, name: nil, phone: nil, origin: "purchase",
               counted: ->(scope) { scope.where.not(paid_at: nil) })
  ].freeze

  module_function

  # Does this organization have patrons at all?
  def for?(organization)
    organization.present? && organization.on_paid_plan? && OpenSections.own_things?(organization, :ticketing)
  end

  # The patron for this email at this organization, made if there is none.
  # nil when the organization has no patrons or the email isn't one.
  def attach!(organization, email:, name: nil, phone: nil, origin: "purchase", at: nil)
    address = email.to_s.strip.downcase
    return nil unless address.match?(URI::MailTo::EMAIL_REGEXP) && for?(organization)

    patron = find(organization, address) || create!(organization, address, name: name, phone: phone, origin: origin, at: at)
    fill_in!(patron, name: name, phone: phone)
    patron
  rescue ActiveRecord::RecordNotUnique
    # Two sales at the same moment: the other one made the patron.
    find(organization, address)
  end

  def find(organization, address)
    PatronEmail.find_by(organization_id: organization.id, email: address.to_s.strip.downcase)&.patron
  end

  # Sets the record's patron, when the record counts and has an email.
  def attach_record!(record)
    source = source_for(record)
    return nil unless source && record.patron_id.nil? && source.counted.call(record.class.where(id: record.id)).exists?

    email, name, phone = details(record, source)
    patron = attach!(record.organization, email: email, name: name, phone: phone, origin: source.origin, at: record.created_at)
    record.update_column(:patron_id, patron.id) if patron
    # "A patron since" is the earliest record, whichever was attached first.
    patron.update_column(:first_seen_at, record.created_at) if patron && record.created_at && (patron.first_seen_at.nil? || record.created_at < patron.first_seen_at)
    patron
  end

  def source_for(record)
    SOURCES.find { |source| source.model == record.class.name }
  end

  def details(record, source)
    if record.is_a?(CourseRegistration)
      person = record.person
      [ person&.email, person&.name, person&.phone ]
    else
      [ record[source.email], record[source.name], (record[source.phone] if source.phone) ]
    end
  end

  # Every record of the organization's that counts and has no patron yet,
  # oldest first so a patron's name and "since" come from the first sale.
  def backfill!(organization)
    return 0 unless for?(organization)

    attached = 0
    SOURCES.each do |source|
      scope = source.counted.call(source.model.constantize.where(patron_id: nil))
      scope = if source.model == "CourseRegistration"
        scope.joins(course_offering: :production).where(productions: { organization_id: organization.id })
      else
        scope.where(organization_id: organization.id)
      end
      # Ids run in the order things were made, so a patron's name and
      # "since" come from the first sale.
      scope.find_each { |record| attached += 1 if attach_record!(record) }
    end
    Figures.refresh_all!(organization)
    attached
  end

  # Two records of the same person: everything of `gone` moves to `keep`,
  # both emails stay on it, and `gone` is removed.
  def merge!(keep, gone)
    raise ArgumentError, "A patron can't be merged with itself" if keep.id == gone.id
    raise ArgumentError, "Both patrons must be the same organization's" unless keep.organization_id == gone.organization_id

    Patron.transaction do
      SOURCES.each { |source| source.model.constantize.where(patron_id: gone.id).update_all(patron_id: keep.id) }
      # Tickets transferred to the patron, and plans on the patron's card.
      TicketTransfer.where(patron_id: gone.id).update_all(patron_id: keep.id)
      TicketPaymentPlan.where(patron_id: gone.id).update_all(patron_id: keep.id)
      gone.emails.update_all(patron_id: keep.id)
      gone.notes.update_all(patron_id: keep.id)
      household = gone.household
      # The saved card follows its plans when the one that stays has none.
      if keep.card_payment_method_id.blank? && gone.card_payment_method_id.present?
        keep.update_columns(stripe_customer_id: gone.stripe_customer_id, card_payment_method_id: gone.card_payment_method_id, card_brand: gone.card_brand, card_last4: gone.card_last4)
      end
      keep.update!(name: keep.name.presence || gone.name, phone: keep.phone.presence || gone.phone, person_id: keep.person_id || gone.person_id,
                   patron_household_id: keep.patron_household_id || gone.patron_household_id,
                   first_seen_at: [ keep.first_seen_at, gone.first_seen_at ].compact.min)
      gone.reload.destroy!
      household&.tidy!
    end
    Figures.refresh!(keep.reload)
    keep
  end

  # Remove this patron's details: the record, its emails, and its notes go.
  # The orders, memberships, and gifts stay as the record of the sale, with
  # no patron; a later purchase makes a new one.
  def remove_details!(patron)
    household = patron.household
    patron.destroy!
    household&.tidy!
  end

  def create!(organization, address, name:, phone:, origin:, at:)
    Patron.transaction(requires_new: true) do
      person = organization.people.where("LOWER(people.email) = ?", address).order(Arel.sql("people.user_id IS NULL")).first
      patron = Patron.create!(organization: organization, name: name.to_s.squish.presence, phone: phone.to_s.squish.presence,
                              person: person, origin: origin, first_seen_at: at || Time.current)
      patron.emails.create!(organization: organization, email: address)
      Webhooks.safely("patron.created") { Webhooks.publish(organization, "patron.created") { { patron: Api::Presenters.patron(patron) } } }
      patron
    end
  end

  def fill_in!(patron, name:, phone:)
    missing = {}
    missing[:name] = name.to_s.squish if patron.name.blank? && name.present?
    missing[:phone] = phone.to_s.squish if patron.phone.blank? && phone.present?
    patron.update_columns(missing.merge(updated_at: Time.current)) if missing.any?
  end
end
