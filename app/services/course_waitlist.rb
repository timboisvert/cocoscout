# frozen_string_literal: true

# A full run's waitlist and a course's next run list (CourseWaitlistEntry),
# modeled on the ticket waitlist (Ticketing::Waitlist).
#
# The waitlist of a full run: a seat that comes back is offered to the
# first person in line and held for them (24 hours unless the organization
# set another length), or the organization offers it by hand. An offer that
# runs out passes to the next person. A held seat counts as taken
# (CourseOffering#effective_registrations_count), and only its person can
# register in it (CourseCheckout).
#
# The next run list of a course: people who want to hear when its next run
# opens. Opening a run to the list is one of three ways (open_to_list!):
# email everyone; a head start of some days before everyone else can
# register; or seats offered in line, each held for some hours.
#
# Notices to people waiting go by email (they need no account); the
# organization hears by notification.
class CourseWaitlist
  class Error < StandardError; end

  OFFERS = { "in_line" => "Offered in line", "by_hand" => "Offered by hand" }.freeze
  WAYS = %w[everyone head_start in_line].freeze
  HOLD_HOURS = (1..336)

  Settings = Data.define(:on, :offers, :hold_hours, :own) do
    def in_line? = offers == "in_line"
  end

  # A course's waitlist settings: its own (CourseSetup), or Courses settings'.
  def self.settings(production)
    organization = production.organization
    setup = production.course_setup
    if setup && !setup.waitlist.nil?
      Settings.new(on: setup.waitlist, offers: setup.waitlist_offers.presence || organization.course_waitlist_offers,
                   hold_hours: setup.waitlist_hold_hours || organization.course_waitlist_hold_hours, own: true)
    else
      Settings.new(on: organization.course_waitlist, offers: organization.course_waitlist_offers, hold_hours: organization.course_waitlist_hold_hours, own: false)
    end
  end

  # Can people join this run's waitlist right now? Only while it is open,
  # full, and its course takes a waitlist.
  def self.open?(offering)
    offering.open? && offering.full? && (offering.closes_at.nil? || Time.current <= offering.closes_at) && settings(offering.production).on
  end

  # Joins a run's waitlist, or with no run the course's next run list.
  def self.join!(production, name:, email:, offering: nil)
    raise Error, "This run isn't taking a waitlist right now." if offering && !open?(offering)

    entry = CourseWaitlistEntry.create!(production: production, course_offering: offering, name: name, email: email)
    CourseWaitlistMailer.joined(entry).deliver_later
    notify_team(entry)
    entry
  rescue ActiveRecord::RecordInvalid => e
    raise Error, e.record.errors.full_messages.to_sentence
  end

  def self.leave!(entry)
    return entry unless entry.live?

    held = entry.offered?
    entry.update!(status: "removed")
    offer_spots!(entry.course_offering) if held && entry.course_offering
    entry
  end

  # Seats came back on a run: offer them to the people in line, one each,
  # while seats last. Nothing when the course offers by hand.
  def self.offer_spots!(offering)
    return [] unless offering.open? && settings(offering.production).in_line?

    offered = []
    offering.waitlist_entries.in_line.to_a.each do |entry|
      break if offering.full?

      offered << entry if offer!(entry)
    end
    offered
  end

  # One person's offer: a seat held for them, emailed. Nil when there is no
  # seat to hold.
  def self.offer!(entry, hours: nil)
    offering = entry.course_offering
    return nil if offering.nil? || !offering.open?

    hours ||= settings(offering.production).hold_hours
    offering.with_lock do
      return nil unless entry.reload.waiting? && !offering.full?

      entry.update!(status: "offered", offered_at: Time.current, offer_expires_at: hours.to_i.hours.from_now)
    end
    CourseWaitlistMailer.offer(entry).deliver_later
    entry
  end

  # The live entry that lets this person into a run: theirs by the link they
  # followed (token), or by the email of the account they are signed in to.
  def self.entry_for(offering, user: nil, token: nil)
    scope = offering.waitlist_entries.where(status: %w[offered invited])
    entry = scope.find_by(token: token) if token.present?
    entry ||= scope.find_by(email: user.email_address.to_s.strip.downcase) if user&.email_address.present?
    return nil if entry.nil? || (entry.offered? && !entry.offer_live?)

    entry
  end

  # They started registering in their held seat: the registration's hold now
  # counts for it, and lasts as long as the offer did.
  def self.claim!(entry, registration)
    if entry.offered?
      registration.update!(expires_at: [ registration.expires_at, entry.offer_expires_at ].compact.max)
      entry.update!(status: "claimed", course_registration: registration)
    else
      entry.update!(course_registration: registration)
    end
  end

  # The sweep (CourseWaitlistJob, every few minutes): people who registered
  # are done; offers that ran out are missed and pass to the next person.
  def self.sweep!(offering = nil)
    scope = CourseWaitlistEntry.where.not(course_offering_id: nil)
    scope = scope.where(course_offering_id: offering.id) if offering
    touched = Set.new

    scope.where(status: %w[claimed invited offered]).where.not(course_registration_id: nil).includes(:course_registration).find_each do |entry|
      registration = entry.course_registration
      if registration.confirmed?
        entry.update!(status: "registered")
      elsif entry.status == "claimed" && (!registration.pending? || registration.hold_expired?)
        miss!(entry)
        touched << entry.course_offering_id
      end
    end
    scope.where(status: "offered").where("offer_expires_at <= ?", Time.current).find_each do |entry|
      miss!(entry)
      touched << entry.course_offering_id
    end

    ids = offering ? [ offering.id ] : (touched.to_a + CourseWaitlistEntry.where(status: "waiting").where.not(course_offering_id: nil).distinct.pluck(:course_offering_id)).uniq
    CourseOffering.where(id: ids, status: "open").includes(production: %i[organization course_setup]).find_each { |run| offer_spots!(run) }
  end

  def self.miss!(entry)
    entry.update!(status: "missed")
    CourseWaitlistMailer.missed(entry).deliver_later
  end

  # Opens a run to its course's next run list, one of three ways:
  #   everyone    everyone on the list hears that registration is open
  #   head_start  they hear now, and can register for +days+ before anyone else
  #   in_line     seats are offered in line, each held for +hours+; the rest
  #               wait on the run's waitlist
  # Returns how many people heard.
  def self.open_to_list!(offering, way:, days: nil, hours: nil)
    raise Error, "Choose how to open this run to the list." unless WAYS.include?(way)
    raise Error, "Open this run's registration first." unless offering.open?

    entries = CourseWaitlistEntry.next_run_list.in_line.where(production_id: offering.production_id).to_a
    raise Error, "Nobody is on the next run list." if entries.empty?

    case way
    when "everyone", "head_start"
      if way == "head_start"
        days = days.to_i
        raise Error, "Enter how many days of head start the list gets." unless days.between?(1, 60)

        offering.update!(head_start_until: days.days.from_now)
      end
      entries.each do |entry|
        entry.update!(course_offering: offering, status: "invited", position: 0)
        CourseWaitlistMailer.run_open(entry).deliver_later
      end
    when "in_line"
      hours = hours.to_i
      raise Error, "Enter how many hours each offer holds a seat." unless HOLD_HOURS.cover?(hours)

      entries.each_with_index { |entry, index| entry.update!(course_offering: offering, position: index + 1) }
      entries.each do |entry|
        break if offering.full?

        offer!(entry, hours: hours)
      end
    end
    entries.size
  end

  # A run has started with people still on its waitlist: they move to the
  # course's next run list, in the order they were waiting, and hear so.
  def self.move_to_next_run_list!(offering)
    moved = 0
    offering.waitlist_entries.in_line.to_a.each do |entry|
      already = CourseWaitlistEntry.next_run_list.live.exists?(production_id: offering.production_id, email: entry.email)
      if already
        entry.update!(status: "removed")
      else
        entry.update!(course_offering: nil, position: 0)
        entry.update!(position: (CourseWaitlistEntry.next_run_list.where(production_id: offering.production_id).maximum(:position) || 0) + 1)
        CourseWaitlistMailer.joined(entry).deliver_later
        moved += 1
      end
    end
    moved
  end

  # The course's team hears that someone joined, as a notification.
  def self.notify_team(entry)
    production = entry.production
    offering = entry.course_offering
    routes = Rails.application.routes.url_helpers
    options = Rails.application.config.action_mailer.default_url_options || {}
    NotificationDeliveryService.deliver_to_team(
      template_key: "course_waitlist_team", production: production,
      variables: { person_name: entry.name, course_title: offering&.title || production.name,
                   list_name: offering ? "the waitlist" : "the next run list",
                   list_url: offering ? routes.manage_course_offering_url(offering, **options) : routes.manage_course_setup_url(production, section: "next_run_list", **options) }
    )
  rescue StandardError => e
    Rails.logger.error("[CourseWaitlist] team notice for entry #{entry.id}: #{e.class}: #{e.message}")
  end
  private_class_method :miss!, :notify_team
end
