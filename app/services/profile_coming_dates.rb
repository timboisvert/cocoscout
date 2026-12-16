# frozen_string_literal: true

# The dates a performer is cast in, for their own public page ("Upcoming
# shows"). Nothing is typed in: it reads the casting.
#
# A date is listed when all of these hold:
# - it is in the future and not canceled;
# - the performer can see the casting themself (the cast is finalized, or
#   they were notified), so nobody is announced before they were told;
# - the organization shows this kind of date publicly, and the production
#   shows its cast, so an organization that hides its cast hides it here too;
# - it is not a course, whose "cast" is its students;
# - the performer has not turned coming dates off, or hidden this one
#   (ProfileHiddenDate).
#
# Each date carries where its tickets are (TicketLink, the one answer every
# page gives).
class ProfileComingDates
  LIMIT = 100

  Entry = Struct.new(:show, :role_names, :ticket_link, keyword_init: true) do
    def production = show.production
    def organization = production.organization
    def name = production.name
    def subtitle = show.name_subtitle

    # The date and time on the venue's own clock, whoever is reading.
    def starts_at
      show.date_and_time.in_time_zone(organization.time_zone.presence || Time.zone)
    rescue ArgumentError
      show.date_and_time
    end

    # The date's own listing, for its starting price while it is on sale.
    def listing = show.ticket_listing
  end

  def self.for(person, at: Time.current) = new(person, at: at).entries

  # through: the last moment a date may start at. whatever_their_switch: for
  # the performer's own post (ProfilePost), which does not ask the switch
  # that keeps coming dates off their public profile. hidden_too: for My
  # Profile, which lists the dates they hid, to show them again.
  def initialize(person, at: Time.current, through: nil, limit: LIMIT, whatever_their_switch: false, hidden_too: false)
    @person = person
    @at = at
    @through = through
    @limit = limit
    @whatever_their_switch = whatever_their_switch
    @hidden_too = hidden_too
  end

  # Whether there is a date to list, without working out where its tickets are.
  def any?
    return false unless @whatever_their_switch || @person.coming_dates_visible?

    assignments.map(&:show).uniq.any? { |show| announced?(show) }
  end

  def entries
    return [] unless @whatever_their_switch || @person.coming_dates_visible?

    shown = assignments.group_by(&:show)
                       .select { |show, _| announced?(show) }
                       .sort_by { |show, _| show.date_and_time }
                       .first(@limit)
    # Where tickets are: the same answer every other page gives (TicketLink).
    links = TicketLink.for_all(shown.map(&:first), public: true)
    shown.map do |show, mine|
      Entry.new(show: show, role_names: mine.filter_map { |assignment| assignment.role&.name }.uniq,
                ticket_link: links[show.id] || TicketLink::NONE)
    end
  end

  private

  def assignments
    found = ShowPersonRoleAssignment
            .visible_to_performers
            .where(assignable_type: "Person", assignable_id: @person.id)
            .where(shows: { canceled: false })
            .where("shows.date_and_time >= ?", @at)
    found = found.where("shows.date_and_time <= ?", @through) if @through
    found = found.where.not(show_id: @person.profile_hidden_dates.select(:show_id)) unless @hidden_too
    found.includes(:role, show: [ :location, { production: [ :organization ] }, { ticket_listing: :ticket_tiers } ])
  end

  def announced?(show)
    production = show.production
    return false if production.type_course?

    production.show_cast_members? && show.public_profile_visible?
  end
end
