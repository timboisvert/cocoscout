# frozen_string_literal: true

# Casting's front page: the coming dates in one list, soonest first, each
# row saying what it still wants (Tim, 2026-12-18; they were split into To
# do and Cast and notified). One row per date, across every production this
# person can open, or one production when it is chosen.
class CastingFrontPage
  # How many dates each list shows before "Show more"
  PAGE = 30

  Row = Struct.new(:show, :filled, :total, :people, :parts, :vacancy, :outs, :waiting, :state, :stack, keyword_init: true) do
    def full? = total.positive? && filled >= total
    def pill = total.zero? ? "No roles yet" : (filled.zero? ? "Not cast" : (full? ? "Fully cast" : "#{filled} of #{total} cast"))
  end

  attr_reader :productions, :past

  def initialize(productions, past: false, all: false, shows: nil)
    @productions = productions
    @past = past
    @all = all || shows.present?
    @shows = shows
  end

  # One date's row, for the Casting card on its own page
  def self.for_show(show) = new(Production.where(id: show.production_id), shows: [ show.id ]).rows.first

  def more? = !@all && scope.count > PAGE

  def rows
    @rows ||= begin
      shows = (@all ? scope : scope.limit(PAGE)).includes(:production, :location).to_a
      ids = shows.map(&:id)
      held = ShowPersonRoleAssignment.where(show_id: ids).includes(:role).order(:position, :id).group_by(&:show_id)
      people = Person.where(id: held.values.flatten.select { |one| one.assignable_type == "Person" }.map(&:assignable_id)).index_by(&:id)
      vacancies = RoleVacancy.active.where(show_id: ids).includes(:vacated_by, :role).order(:id).group_by(&:show_id)
      notified = ShowCastNotification.cast_notifications.where(show_id: ids, assignable_type: "Person").pluck(:show_id, :assignable_id).group_by(&:first).transform_values { |all| all.map(&:last) }
      shows.map do |show|
        # In the order of the roles or the running order, show roles after the acts
        mine = held[show.id].to_a.sort_by { |one| [ one.role&.standing? ? 1 : 0, one.role&.position || 0, one.position || 0, one.id ] }
        # A spot kept for a show is open until its show is chosen (Show#casting_progress).
        all_roles = show.available_roles.to_a
        total = all_roles.reject(&:break?).sum(&:quantity) + all_roles.count(&:show_spot?)
        vacancy = vacancies[show.id]&.first
        # What each person plays on this date, for the name under the pointer
        parts = mine.select { |one| one.assignable_type == "Person" }.group_by(&:assignable_id).transform_values { |all| ActAssignmentLabeler.labels(all, show: show).to_sentence }
        row = Row.new(show: show, parts: parts, filled: [ mine.size + all_roles.count(&:guest_show?), total ].min, total: total, vacancy: vacancy,
                      people: mine.filter_map { |one| people[one.assignable_id] if one.assignable_type == "Person" }.uniq)
        # The faces in order, with a show that sits in the order in its
        # place among them (a Role that holds a show, chosen or not).
        spots = show.available_roles.to_a.select(&:show_spot?)
        row.stack = if spots.any?
          place = ->(role) { [ role&.standing? ? 1 : 0, role&.position || 0 ] }
          cast = mine.select { |one| one.assignable_type == "Person" }.filter_map { |one| [ place.call(one.role) + [ 0 ], people[one.assignable_id] ] if people[one.assignable_id] }
          (cast + spots.map { |role| [ place.call(role) + [ 1 ], role ] }).sort_by(&:first).map(&:last).uniq
        else
          row.people
        end
        # Who can't make it, each with what they were cast in. On linked
        # dates the person stays cast; otherwise their spot is open.
        row.outs = vacancies[show.id].to_a.select { |one| one.vacated_by.is_a?(Person) }.group_by(&:vacated_by).map do |person, theirs|
          [ person, ActAssignmentLabeler.labels(theirs.map(&:role), show: show).to_sentence ]
        end
        # How many of the cast have not been notified, for the pill of a date that is cast
        row.waiting = (row.people.map(&:id) - notified[show.id].to_a).size
        # "Not notified" is about people, as the date's own page counts
        # them, and its Notify button shows on the same terms: a full cast
        # everyone has heard about is done, finalized or not (Tim, 2026-12-18: the list said not notified, the cast page
        # said everyone was).
        row.state = if past then :past
        elsif vacancy then :replace
        elsif !row.full? then :cast
        elsif row.waiting.positive? && !show.casting_finalized? then :notify
        else :done
        end
        row
      end
    end
  end

  private

  def scope
    return Show.where(production: productions, id: @shows).order(:date_and_time) if @shows

    base = Show.where(production: productions, casting_enabled: true, canceled: [ false, nil ])
    past ? base.where("date_and_time < ?", Time.current).order(date_and_time: :desc) : base.where("date_and_time >= ?", Time.current).order(:date_and_time)
  end
end
