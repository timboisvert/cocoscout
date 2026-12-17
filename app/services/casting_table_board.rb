# frozen_string_literal: true

# Everything the casting table draws: people down the side, dates across
# the top, and in each square what that person is doing on that date. Chosen
# here (on this table, not yet real), already cast, or what they answered
# about being available.
class CastingTableBoard
  Square = Struct.new(:state, :label, :short, :detail, :busy, :here, keyword_init: true) do
    def taken? = %i[chosen cast].include?(state)
  end
  Check = Struct.new(:words, :show, :person, keyword_init: true)

  STATES = { "available" => :available, "unavailable" => :unavailable }.freeze
  WORDS = { available: "Available", unavailable: "Unavailable", none: "No answer" }.freeze

  attr_reader :table

  def initialize(table)
    @table = table
  end

  def shows = @shows ||= table.shows.includes(:production, :location).order(:date_and_time).to_a
  def productions = @productions ||= table.productions.order(:name).to_a

  def people
    @people ||= Person.where(id: table.casting_table_members.where(memberable_type: "Person").select(:memberable_id))
                      .includes(profile_headshots: { image_attachment: :blob }).order(:name).to_a
  end

  def roles(show) = (@roles ||= {})[show.id] ||= show.available_roles.order(:position).to_a
  def numbers(show) = (@numbers ||= {})[show.id] ||= Role.lineup_numbers_for(roles(show))
  def spots(show) = roles(show).sum(&:total_slots)

  def does(person) = (@does ||= CastingLabels.new(table.organization).names_by_person(people, CastingLabel::DOES)).fetch(person.id, [])

  # What is chosen on this table and not yet real. Finalizing makes each one
  # real and keeps its row, so a finalized table's rows are never counted twice.
  def chosen
    @chosen ||= begin
      real = cast.values.flatten.to_set { |one| [ one.show_id, one.role_id, one.assignable_type, one.assignable_id ] }
      table.casting_table_draft_assignments.includes(:role).reject { |one| real.include?([ one.show_id, one.role_id, one.assignable_type, one.assignable_id ]) }
           .group_by { |one| [ one.show_id, one.assignable_id ] }
    end
  end

  def cast
    @cast ||= ShowPersonRoleAssignment.where(show_id: shows.map(&:id)).includes(:role).group_by { |one| [ one.show_id, (one.assignable_id if one.assignable_type == "Person") ] }
  end

  def availability
    @availability ||= ShowAvailability.where(show_id: shows.map(&:id), available_entity_type: "Person", available_entity_id: people.map(&:id))
                                      .to_h { |one| [ [ one.show_id, one.available_entity_id ], one ] }
  end

  def busy(show) = (@busy ||= {})[show.id] ||= CastingConflicts.busy_map(show: show, members: people)

  def square(show, person)
    here = chosen[[ show.id, person.id ]].to_a
    real = cast[[ show.id, person.id ]].to_a
    answer = STATES.fetch(availability[[ show.id, person.id ]]&.status.to_s, :none)
    overlaps = busy(show)["Person_#{person.id}"].to_a.select(&:overlap?)
    all = (real + here).sort_by { |one| [ numbers(show)[one.role_id] || 999, one.role.position.to_i ] }
    return Square.new(state: answer, label: WORDS[answer], short: "", detail: WORDS[answer], busy: overlaps.any?, here: 0) if all.empty?

    names = all.map { |one| one.role.display_name(number: numbers(show)[one.role_id], show: show) }
    numbered = all.map { |one| numbers(show)[one.role_id] }
    label = if all.one? then names.first
    elsif numbered.all? then "Acts #{numbered.join(', ')}"
    else "#{all.size} roles"
    end
    short = all.map { |one| numbers(show)[one.role_id] || one.role.name[0].to_s.upcase }.join(",")
    Square.new(state: here.any? ? :chosen : :cast, label: label, short: short, detail: names.join(" · "), busy: overlaps.any?, here: here.size)
  end

  # A spot holds one person however many were put in it, so a date never
  # reads "10 of 9"
  def filled(show)
    (@filled ||= {})[show.id] ||= begin
      held = Hash.new(0)
      [ cast, chosen ].each { |set| set.each { |(id, _), list| list.each { |one| held[one.role_id] += 1 } if id == show.id } }
      roles(show).reject(&:break?).sum { |role| [ held[role.id], role.total_slots ].min }
    end
  end
  def full?(show) = spots(show).positive? && filled(show) >= spots(show)

  # How many times this person is on these dates, cast or chosen
  def times(person) = (@times ||= people.index_with { |one| shows.sum { |show| cast[[ show.id, one.id ]].to_a.size + chosen[[ show.id, one.id ]].to_a.size } })[person]

  def here = chosen.values.sum(&:size)
  def total_filled = shows.sum { |show| filled(show) }
  def total_spots = shows.sum { |show| spots(show) }

  # What is worth a second look before finalizing: someone chosen for a date
  # they said they can't make, a date that overlaps another they are cast in,
  # or a role or act whose list they are not on.
  def checks
    @checks ||= shows.flat_map do |show|
      date = show.date_and_time.strftime("%A, %B %-d")
      people.flat_map do |person|
        here = chosen[[ show.id, person.id ]].to_a
        next [] if here.empty?

        found = []
        found << "#{person.name} is chosen for #{date} and said they are unavailable." if availability[[ show.id, person.id ]]&.status.to_s == "unavailable"
        busy(show)["Person_#{person.id}"].to_a.select(&:overlap?).each { |one| found << "#{person.name} on #{date}: #{one.message.sub("They're already cast", 'also cast')}" }
        here.each do |one|
          next unless one.role.narrowed? && !one.role.eligible?(person)

          found << "#{person.name} is not on the list of who can fill #{one.role.display_name(number: numbers(show)[one.role_id], show: show)} on #{date}."
        end
        found.map { |words| Check.new(words: words, show: show, person: person) }
      end
    end
  end

  # One date as a list of its spots, for a phone: who has each, or nobody
  Spot = Struct.new(:role, :number, :person, :name, :here, keyword_init: true)

  def spots_of(show)
    by_role = Hash.new { |hash, key| hash[key] = [] }
    by_id = people.index_by(&:id)
    cast.each { |(id, _), list| list.each { |one| by_role[one.role_id] << [ one, false ] } if id == show.id }
    chosen.each { |(id, _), list| list.each { |one| by_role[one.role_id] << [ one, true ] } if id == show.id }
    roles(show).partition(&:standing?).flatten.flat_map do |role|
      next [ Spot.new(role: role) ] if role.break?

      holders = by_role[role.id]
      Array.new([ role.total_slots, holders.size ].max) do |index|
        one, here = holders[index]
        person = one && (by_id[one.assignable_id] || one.assignable)
        Spot.new(role: role, number: numbers(show)[role.id], person: person, name: person&.name || one&.try(:guest_name), here: here)
      end
    end
  end
end
