# frozen_string_literal: true

# A performer adds a show they are in (My Profile, Upcoming shows). Before it
# is added, the shows already here at that venue around that time are asked
# about: one another performer added, or an organization's own date. Saying
# "I'm in this one" puts them in the same record, which is how one show stays
# one show however many performers list it.
#
#   add = OutsideShowAdd.new(person, params)
#   add.save   # :added, :asks (see candidates), or :invalid (see errors)
class OutsideShowAdd
  Candidate = Data.define(:key, :name, :at)

  attr_reader :errors, :candidates, :entry

  # same: "outside-5" or "show-12", the one they said they are in, or
  # "different"; blank asks.
  def initialize(person, given, editing: nil)
    @person = person
    @given = given
    @editing = editing
    @errors = {}
    @candidates = []
  end

  def save
    find_the_venue
    read_the_time
    @errors[:name] = "Enter the name of the show." if @given[:name].to_s.squish.blank?
    return :invalid if @errors.any?
    return too_many if @editing.nil? && @person.outside_show_people.joins(:outside_show).where("outside_shows.starts_at >= ?", Time.current).count >= OutsideShow::MOST_AT_A_TIME

    unless @given[:same] == "different"
      @candidates = find_candidates
      chosen = @candidates.find { |one| one.key == @given[:same] }
      return join(chosen) if chosen
      return :asks if @candidates.any?
    end
    save_their_own
  end

  def venue_name = @venue.name

  private

  def find_the_venue
    @venue = if @given[:venue_id].present? then Venue.shared.find_by(id: @given[:venue_id])
    elsif (place = @given[:place]) && Venue::PLACE_FIELDS.excluding("address2").all? { |field| place[field].present? }
      home = ActiveModel::Type::Boolean.new.cast(place[:private_home]) || false
      fields = place.slice(*Venue::PLACE_FIELDS).to_h.symbolize_keys
      (Venue.already_here(**fields.except(:address2)) unless home) || Venue.new(**fields, private_home: home, venue_type: :theater)
    end
    # Editing one at someone's home keeps it there.
    @venue ||= @editing.venue if @editing && @given[:venue_id].to_i == @editing.venue_id
    @errors[:venue] = "Choose the venue." if @venue.nil?
  end

  # On the venue's own clock.
  def read_the_time
    @errors[:date] = "Enter the date." if @given[:date].blank?
    @errors[:time] = "Enter the time." if @given[:time].blank?
    return if @errors.any?

    @at = @venue.zone.strptime("#{@given[:date]} #{@given[:time]}", "%Y-%m-%d %H:%M")
    @errors[:date] = "Enter a date that hasn't passed." if @at < Time.current
    @errors[:date] = "Enter a date in the next 2 years." if @at > 2.years.from_now
  rescue ArgumentError
    @errors[:date] = "Enter the date."
  end

  def too_many
    @errors[:base] = "You have #{OutsideShow::MOST_AT_A_TIME} upcoming shows here, which is the most there can be."
    :invalid
  end

  def find_candidates
    return [] if @venue.new_record?

    around = (@at - OutsideShow::MIGHT_BE_THE_SAME)..(@at + OutsideShow::MIGHT_BE_THE_SAME)
    added = OutsideShow.where(venue_id: @venue.id).where.not(id: @editing&.id).left_joins(:show)
                       .where(outside_shows: { starts_at: around }).or(OutsideShow.where(venue_id: @venue.id).where.not(id: @editing&.id).left_joins(:show).where(shows: { date_and_time: around }))
                       .where(id: OutsideShowPerson.select(:outside_show_id)).includes(show: { production: :organization }).select(&:on?)
    dates = Show.joins(:location).where(locations: { venue_id: @venue.id }, canceled: false, date_and_time: around).where.not(id: added.map(&:show_id).compact)
                .includes(production: :organization).select { |show| OutsideShow.public_date?(show) }
    found = added.map { |one| Candidate.new(key: "outside-#{one.id}", name: one.title, at: one.local_time) } +
            dates.map { |show| Candidate.new(key: "show-#{show.id}", name: show.production.name, at: show.date_and_time.in_time_zone(OutsideShow.zone_of(show))) }
    typed = @given[:name]
    found.sort_by { |one| [ VenueWords.similar_names?(one.name, typed) ? 0 : 1, (one.at - @at).abs ] }.first(5)
  end

  def join(chosen)
    kind, id = chosen.key.split("-")
    OutsideShow.transaction do
      show = Show.find(id) if kind == "show"
      outside = show ? (OutsideShow.find_by(show_id: show.id) || OutsideShow.create!(show: show, venue: @venue, name: show.production.name.first(120), starts_at: show.date_and_time, added_by_person: @person)) : OutsideShow.find(id)
      return already_listed if listed?(outside)

      put_in(outside)
      # They changed theirs into one that is here already.
      leave(@editing) if @editing
    end
    :added
  end

  def save_their_own
    outside = @editing || OutsideShow.new(added_by_person: @person)
    outside.assign_attributes(venue: @venue, name: @given[:name], room_name: room_name, starts_at: @at, tickets_url: @given[:tickets_url])
    return already_listed if @editing.nil? && twice?(outside)

    unless outside.valid?
      outside.errors.each { |error| @errors[error.attribute == :venue ? :base : error.attribute] ||= error.message }
      return :invalid
    end
    was = outside.venue_id_was
    OutsideShow.transaction do
      @venue.save! if @venue.new_record?
      outside.update!(venue: @venue)
      put_in(outside) unless @editing
    end
    OutsideShow.forget_a_home(was) if was && was != outside.venue_id
    :added
  rescue ActiveRecord::RecordInvalid => e
    @errors[:base] = e.record.errors.map(&:message).first
    :invalid
  end

  # As the venue's list spells it, when it is one of those.
  def room_name
    typed = @given[:room_name].to_s.squish
    @venue.room_names.find { |name| VenueWords.room_key(name) == VenueWords.room_key(typed) } || typed
  end

  def put_in(outside) = (@entry = outside.outside_show_people.find_or_create_by!(person: @person))

  def leave(outside)
    outside.outside_show_people.where(person: @person).delete_all
    outside.destroy! if outside.outside_show_people.none?
  end

  # In it already, or cast in it.
  def listed?(outside)
    @person.outside_show_people.exists?(outside_show_id: outside.id) ||
      (outside.show_id && ProfileComingDates.new(@person, whatever_their_switch: true, hidden_too: true).cast_in?(outside.show_id))
  end

  def twice?(outside)
    return false if @venue.new_record?

    @person.outside_shows.where(venue_id: @venue.id, starts_at: @at).any? { |one| VenueWords.same_name?(one.title, outside.name) }
  end

  def already_listed
    @errors[:base] = "This show is already in your list."
    :invalid
  end
end
