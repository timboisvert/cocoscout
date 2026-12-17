# frozen_string_literal: true

# The productions this person can write to the team of, as a performer: the
# Contact-the-team card on the one Messages page (and My's thread pages).
module ContactableProductions
  extend ActiveSupport::Concern

  private

  # Get productions where user is in the talent pool (can contact the team)
  def productions_user_can_contact
    return [] unless Current.user.person

    people_ids = Current.user.people.active.pluck(:id)
    return [] if people_ids.empty?

    production_ids = Set.new

    # Productions that cast from them
    production_ids.merge(CastFrom.production_ids(people_ids))

    # Productions where user is cast in shows
    if people_ids.any?
      cast_production_ids = Production
        .joins(shows: :show_person_role_assignments)
        .where(show_person_role_assignments: { assignable_type: "Person", assignable_id: people_ids })
        .distinct
        .pluck(:id)
      production_ids.merge(cast_production_ids)
    end

    Production.where(id: production_ids).includes(:organization).order(:name)
  end

  # Why this person can write to each production's team, for the Message a
  # production sheet: the next show they're cast in, else that they've been
  # cast, else that they're in its talent pool. { production_id => words }
  def contact_reasons(productions)
    people_ids = Current.user.people.active.pluck(:id)
    assigned = ShowPersonRoleAssignment.joins(:show)
      .where(shows: { production_id: productions.map(&:id), canceled: false })
      .where(assignable_type: "Person", assignable_id: people_ids)
    next_show = assigned.where("shows.date_and_time >= ?", Time.current).group("shows.production_id").minimum("shows.date_and_time")
    cast_ever = assigned.distinct.pluck("shows.production_id").to_set

    productions.to_h do |production|
      words = if (at = next_show[production.id])
        "You're cast #{at.in_time_zone.strftime('%a, %b %-d')}"
      elsif cast_ever.include?(production.id)
        "You've been cast in its shows"
      else
        "In its talent pool"
      end
      [ production.id, words ]
    end
  end
end
