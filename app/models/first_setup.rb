# frozen_string_literal: true

# A new person's way from "Start free" to a show on sale
# (Manage::ProducerSetupController; the screens Tim approved on 2026-12-16:
# https://claude.ai/artifact/QjPP4DGCLPZFJ6n6g9yMzm).
#
# Each step saves real records: the organization with its venue and time
# zone, then the production with its dates, then its ticket types. Going back
# changes those same records. One row per organization remembers what was
# answered, so they can leave and finish another day. Someone who already has an
# organization sets up another the same way ("another" in its answers). Nothing is on sale, and Pro isn't
# requested, until "Put it on sale".
class FirstSetup < ApplicationRecord
  KINDS = %w[venue producer].freeze
  REPEATS = %w[once weekly].freeze
  # How far ahead a weekly show can be entered here.
  LONGEST_RUN = 2.years
  # How long a payment page stays open: Pro starting after that was for
  # something else, and must not put a show on sale.
  PAYMENT_WINDOW = 24.hours

  # What a step couldn't save, by field.
  class Invalid < StandardError
    attr_reader :errors

    def initialize(errors)
      @errors = errors.stringify_keys
      super(errors.values.first)
    end
  end

  belongs_to :user
  belongs_to :organization, optional: true
  belongs_to :location, optional: true
  belongs_to :production, optional: true

  scope :unfinished, -> { where(finished_at: nil) }

  validates :kind, inclusion: { in: KINDS }, allow_nil: true

  # The setup this person goes on with: the one of the organization they're
  # in, or a new one.
  def self.for(user, organization: nil)
    mine = where(user: user)
    return mine.find_by(organization: organization) || draft_for(user) if organization

    mine.where(organization: user.accessible_organizations).order(:id).last || draft_for(user)
  end

  # The setup with no organization yet. One that ended, and whose
  # organization is gone, starts over.
  def self.draft_for(user)
    setup = where(user: user, organization: nil).order(:id).last || new(user: user)
    if setup.finished_at || setup.production_id
      setup.assign_attributes(kind: nil, location: nil, production: nil, answers: {}, sale_requested_at: nil, finished_at: nil, reminder_closed_at: nil)
    end
    setup
  end

  # The setup Home reminds this person to finish: theirs, not closed, and
  # still the way to a show on sale. Someone who added a show or answered
  # about tickets somewhere else in CocoScout has nothing left to finish here.
  def self.to_remind(user, organization)
    setup = unfinished.where(reminder_closed_at: nil).find_by(user: user, organization: organization)
    setup if setup&.left_to_finish?
  end

  # Pro has started for an organization, from the page they came back to or
  # from the payment provider's own message, in either order or both: the
  # show they went to pay for goes on sale, once.
  def self.pro_started!(organization)
    setup = find_by(organization: organization, finished_at: nil, sale_requested_at: PAYMENT_WINDOW.ago..)
    setup if setup&.put_on_sale!
  rescue TicketsAnswer::Error, ActiveRecord::RecordInvalid => e
    # Pro has started either way: the show waits on Ticketing's list.
    Rails.error.report(e, handled: true)
    nil
  end

  # The setup whose show is ready but not on sale, for an organization that
  # sells nothing yet: Ticketing shows what's left (Manage::PaidFeatureGate).
  def self.waiting_to_sell(organization)
    setup = unfinished.includes(production: :production_ticketing).find_by(organization: organization)
    setup if setup&.unfinished_sale? && setup.tickets_ready? && !organization.ticketing_profile&.enabled?
  end

  def venue? = kind == "venue"
  def open? = finished_at.nil?

  # Still on its way to being on sale, with a show made.
  def unfinished_sale? = open? && production.present? && !on_sale?

  def on_sale? = production&.production_ticketing&.enabled? || false

  def tiers = production&.production_ticketing&.ticket_tiers&.active.to_a
  def tickets_ready? = production&.tickets_mode == "cocoscout" && tiers.any?

  # The first step that isn't done.
  def next_step
    return :who if kind.blank?
    return :organization if organization.nil?
    return :show if production.nil?

    tickets_ready? ? :page : :tickets
  end

  def left_to_finish?
    return false unless open? && organization
    return organization.productions.none? if production.nil?

    !on_sale? && !production.archived? && !production.tickets_mode.in?(%w[elsewhere none]) && !organization.ticketing_profile&.enabled?
  end

  # Every date entered has passed, or none is left.
  def dates_passed? = production.present? && production.shows.where(canceled: false, date_and_time: Time.current..).none?

  # For someone who already had an organization, or was on a team.
  def another? = answers["another"] == true

  # The contract they're creating an organization to connect: it needs the
  # organization only, so the setup ends there.
  def contract_id = answers["contract_id"]

  def answer(step) = answers.fetch(step.to_s, {})

  def finish! = update!(finished_at: Time.current)

  # ---- the steps ----

  # A venue's organization is at the venue, in its time zone. A producer's
  # has no venue yet, so it starts in the time zone of their browser.
  # nonprofit: the step's one question (1.6), true or false; nil leaves the
  # organization's answer as it is.
  def save_organization!(name:, venue: nil, time_zone: nil, nonprofit: nil)
    errors = {}
    errors[:venue] = "Choose your venue, or add it." if venue? && venue.nil?
    errors[:name] = "Enter your organization's name." if name.blank?
    raise Invalid, errors if errors.any?

    zone = TimeZones.choices.map(&:name).find { |choice| choice == time_zone } || venue&.time_zone || organization&.time_zone || TimeZones.default
    transaction do
      made = organization.nil?
      self.organization ||= Organization.new(owner: user)
      moved = organization.persisted? && organization.time_zone != zone
      organization.update!(name: name, time_zone: zone)
      OrganizationRole.create!(user: user, organization: organization, company_role: "manager") if made
      organization.nonprofit_status.answer!(nonprofit, by: user) unless nonprofit.nil? || nonprofit == organization.nonprofit
      use_venue!(venue) if venue
      save!
      # Dates entered before the clock changed keep the hour they were given.
      make_dates! if moved && production
    end
  end

  def save_show!(details, venue: nil)
    details = details.to_h.stringify_keys.transform_values { |value| value.to_s.strip }
    details["repeats"] = "weekly" unless details["repeats"].in?(REPEATS)
    raise Invalid, { base: "This show is already on sale. Change it in Productions." } if on_sale?

    errors = show_errors(details)
    errors[:venue] = "Choose the venue, or add it." if !venue? && venue.nil? && location.nil?
    raise Invalid, errors if errors.any?

    transaction do
      use_venue!(venue) if venue && !venue?
      was = answer(:show)
      self.answers = answers.merge("show" => details)
      self.production ||= organization.productions.new(casting_source: "talent_pool")
      # A venue's show is usually cast by whoever produces it.
      production.casts_people = !venue? if production.new_record?
      production.update!(name: details["name"], genre: details["genre"])
      save!
      # A venue of the producer's can be in another time zone.
      if venue && !venue? && organization.time_zone != venue.time_zone
        organization.update!(time_zone: venue.time_zone)
        was = nil
      end
      make_dates! unless was&.except("name", "genre") == details.except("name", "genre") && production.shows.exists?
    end
  rescue ActiveRecord::RecordInvalid => e
    # The organization's own limits (six events a month on the Producer plan).
    raise Invalid, { base: e.record.errors.full_messages.to_sentence }
  end

  def save_tickets!(mode:, url: nil, tiers: [], fee_mode: nil)
    if mode == "cocoscout"
      rows = Array(tiers).map(&:stringify_keys).reject { |row| row.values_at("name", "price", "seats").all?(&:blank?) }
      raise Invalid, { tiers: "Add a ticket type with its price." } if rows.empty?
      raise Invalid, { tiers: "Enter a name for each ticket type." } if rows.any? { |row| row["name"].blank? }
      raise Invalid, { tiers: "Enter a price for each ticket type. Enter 0 for a ticket that costs nothing." } unless rows.all? { |row| row["price"].to_s.delete("$, ").match?(/\A\d+(\.\d{1,2})?\z/) }
      raise Invalid, { tiers: "Enter how many seats each ticket type has." } unless rows.all? { |row| row["seats"].to_s.match?(/\A[1-9]\d{0,5}\z/) }

      TicketsAnswer.prepare!(production, tiers: rows, fee_mode: fee_mode)
    else
      TicketsAnswer.apply!(production, mode: mode, url: url)
      production.ticket_listings.where(status: "draft").destroy_all
    end
  rescue TicketsAnswer::Error => e
    raise Invalid, { (mode == "elsewhere" ? :url : :base) => e.message }
  end

  # On sale, with the owner's email address for buyers' questions until they
  # enter another. Safe to run twice; true the one time it did it.
  def put_on_sale!
    with_lock do
      return false if finished_at || !tickets_ready?

      TimeZones.use(organization.time_zone) do
        TicketsAnswer.sell_here!(production, tiers: [], fee_mode: nil, schedule_mode: "immediate", opens_days_before: nil)
      end
      profile = TicketingProfile.for(organization)
      profile.update!(support_email: user.email_address) if profile.support_email.blank?
      finish!
      true
    end
  end

  # ---- what the screens say ----

  # The first date that can go on sale; nil when every one has passed.
  def first_listing
    production.ticket_listings.joins(:show).where(shows: { canceled: false, date_and_time: Time.current.. }).order("shows.date_and_time").first
  end

  # "Every Friday at 8:00 PM, from January 8 to March 26, 2027": the words
  # setup_show_controller.js writes while the show is being entered.
  def schedule_words
    shows = production.shows.order(:date_and_time).pluck(:date_and_time).map { |at| at.in_time_zone(organization.time_zone) }
    return "" if shows.empty?

    first, last = shows.first, shows.last
    time = first.strftime("%-l:%M %p")
    return "#{first.strftime('%A, %B %-d, %Y')}, at #{time}" if shows.one?

    "Every #{first.strftime('%A')} at #{time}, from #{first.strftime(first.year == last.year ? '%B %-d' : '%B %-d, %Y')} to #{last.strftime('%B %-d, %Y')}"
  end

  # Monthly Pro's first bill: the rest of this month, by the day, on the 1st.
  def self.first_bill(now: Time.current)
    starting = Organization.new(pro_monthly_from: now)
    { on: now.to_date.next_month.beginning_of_month, cents: UsageRules.pro_cents(starting, now.to_date.beginning_of_month),
      from: now.to_date, to: now.to_date.end_of_month }
  end

  private

  # The organization's location is at this venue, its dates with it.
  def use_venue!(venue)
    if location
      return if venue.venue && location.venue_id == venue.venue.id

      location.update!(venue.location_attributes)
    else
      self.location = organization.locations.create!(venue.location_attributes)
    end
  end

  def show_errors(details)
    errors = {}
    errors[:name] = "Enter the show's name." if details["name"].blank?
    errors[:genre] = "Choose the kind of show." unless ProductionGenres.keys.include?(details["genre"])
    first = date(details["first_date"])
    errors[:first_date] = "Choose the #{'first ' if details['repeats'] == 'weekly'}date." unless first
    errors[:time] = "Enter the time it starts." unless details["time"].match?(/\A([01]?\d|2[0-3]):[0-5]\d\z/)
    errors[:duration] = "Choose how long it lasts." unless details["duration"].to_i.between?(15, 24 * 60)
    return errors if errors[:first_date] || errors[:time]

    zone = ActiveSupport::TimeZone[organization.time_zone]
    errors[:first_date] = "Choose a date and time that haven't passed." if zone.parse("#{first} #{details['time']}").past?
    return errors unless details["repeats"] == "weekly"

    last = date(details["last_date"])
    if last.nil? then errors[:last_date] = "Choose the last date."
    elsif last < first then errors[:last_date] = "Choose a last date after the first."
    elsif last > first + LONGEST_RUN then errors[:last_date] = "Choose a last date within two years of the first."
    end
    errors
  end

  def date(text)
    Date.iso8601(text.to_s)
  rescue Date::Error
    nil
  end

  # The production's dates, made again from what was answered. Nothing is on
  # sale and nobody is cast yet, so the ones there before can go.
  def make_dates!
    details = answer(:show)
    production.shows.destroy_all
    zone = ActiveSupport::TimeZone[organization.time_zone]
    first = date(details["first_date"])
    weekly = details["repeats"] == "weekly"
    days = weekly ? (first..date(details["last_date"])).step(7) : [ first ]
    group = SecureRandom.uuid if weekly
    TimeZones.use(organization.time_zone) do
      days.each do |day|
        production.shows.create!(event_type: "show", date_and_time: zone.parse("#{day} #{details['time']}"), duration_minutes: details["duration"].to_i,
                                 location: location, recurrence_group_id: group, recurrence_pattern: (weekly ? "weekly" : nil))
      end
      ProductionTicketingDates.draft!(production.production_ticketing) if tickets_ready?
    end
  end
end
