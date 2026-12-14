# frozen_string_literal: true

# The shows a performer was in on CocoScout, for their credits ("3 shows you
# were in are not in your credits"). Nothing is typed in: it reads the
# casting, and a credit made from it is confirmed by the organization.
#
# A production counts when the performer was cast on a date of it that:
# - has been played, and was not canceled;
# - is not a rehearsal or a meeting, which nobody was cast in for an audience;
# - is the organization's own production, not a course (whose "cast" is its
#   students) or a show under contract;
# - the organization shows publicly, with its cast, so an organization that
#   hides its cast is never named on a performer's page (the same rule as
#   the coming dates there, ProfileComingDates).
#
# The show's name, the organization, and the years come from the
# organization; the role's wording starts as the role they played most and
# is the performer's to change, with the section, the link, and the note.
# A show they untick, and a confirmed credit they remove, is left off and
# not offered again; it stays in the list, unticked, if they change their
# mind.
class ProfileShowCredits
  ROLES_NAMED = 2

  Entry = Struct.new(:production, :organization_name, :role_names, :dates, :first_year, :last_year, :left_off, keyword_init: true) do
    def id = production.id
    def title = production.name

    # "Host" / "Host and Performer"
    def role = role_names.first(ROLES_NAMED).to_sentence

    def years = first_year == last_year ? first_year.to_s : "#{first_year} to #{last_year}"

    # "Host · Blue Room Theater · 2024 to 2026 · 31 dates"
    def meta
      [ role.presence, organization_name, years, "#{dates} #{'date'.pluralize(dates)}" ].compact.join(" · ")
    end
  end

  def initialize(person, at: Time.current)
    @person = person
    @at = at
  end

  # Every production they played, by its id.
  def played
    @played ||= assignments.group_by { |assignment| assignment.show.production }.to_h do |production, mine|
      zone = production.organization.time_zone.presence || "UTC"
      years = mine.map { |assignment| year_of(assignment.show, zone) }
      roles = mine.filter_map { |assignment| assignment.role&.name }.tally.sort_by { |name, count| [ -count, name ] }.map(&:first)
      [ production.id, Entry.new(production: production, organization_name: production.organization.name, role_names: roles,
                                 dates: mine.map(&:show_id).uniq.size, first_year: years.min, last_year: years.max,
                                 left_off: @person.shows_left_off_credits.include?(production.id)) ]
    end
  end

  # The ones that are not in their credits, the latest first.
  def entries
    @entries ||= begin
      have = @person.performance_credits.filter_map(&:production_id)
      played.values.reject { |entry| have.include?(entry.id) }.sort_by { |entry| [ -entry.last_year, entry.title.to_s.downcase ] }
    end
  end

  # What the editor asks about: the ones never left off.
  def offered = entries.reject(&:left_off)

  def left_off = entries.select(&:left_off)

  # Adds a confirmed credit for each of these productions; one they already
  # typed in under the same name is confirmed where it is, with their role,
  # section, link, and note kept. Returns the credits.
  def add!(production_ids, section_choice: "")
    wanted = entries.select { |entry| production_ids.include?(entry.id) }
    credits = wanted.filter_map do |entry|
      credit = own_credit_named(entry.title) || @person.performance_credits.build(role: entry.role, section_choice: section_choice.to_s)
      credit if confirm(credit, entry)
    end
    remember_left_off(@person.shows_left_off_credits - wanted.map(&:id))
    @entries = nil
    credits
  end

  # These are not offered again.
  def leave_off!(production_ids)
    remember_left_off(@person.shows_left_off_credits | (production_ids & entries.map(&:id)))
    @played = @entries = nil
  end

  # Keeps confirmed credits true: the name, the organization, and the years
  # as they are now; and one the organization no longer has them in (they
  # were taken off its dates, or it hid its cast) goes back to being the
  # performer's own. Saves only what changed.
  def sync!
    @person.performance_credits.select(&:confirmed?).each do |credit|
      entry = played[credit.production_id]
      next credit.unconfirm if entry.nil?

      confirm(credit, entry) if stale?(credit, entry)
    end
  end

  private

  def confirm(credit, entry)
    credit.confirm(production: entry.production, title: entry.title, location: entry.organization_name,
                   year_start: entry.first_year, year_end: entry.last_year)
  end

  def stale?(credit, entry)
    credit.title != entry.title.to_s.truncate(200) || credit.location != entry.organization_name.to_s.truncate(100) ||
      credit.year_start != entry.first_year || (credit.year_end || credit.year_start) != entry.last_year || credit.ongoing?
  end

  def own_credit_named(title)
    wanted = title.to_s.squish.downcase
    @person.performance_credits.detect { |credit| credit.persisted? && !credit.confirmed? && credit.title.to_s.squish.downcase == wanted }
  end

  def remember_left_off(ids)
    return if ids.sort == @person.shows_left_off_credits.sort

    @person.update_column(:shows_left_off_credits, ids)
  end

  def assignments
    ShowPersonRoleAssignment
      .where(assignable_type: "Person", assignable_id: @person.id)
      .joins(show: :production)
      .where(shows: { canceled: false }, productions: { production_type: "in_house" })
      .where("shows.date_and_time < ?", @at)
      .where.not(shows: { event_type: ProfileCard::NOT_COUNTED })
      .includes(:role, show: { production: :organization })
      .select { |assignment| assignment.show.production.show_cast_members? && assignment.show.public_profile_visible? }
  end

  def year_of(show, zone)
    show.date_and_time.in_time_zone(zone).year
  rescue ArgumentError
    show.date_and_time.year
  end
end
