# frozen_string_literal: true

# When a role is really a shift (Tim and Andie, 2026-12-16): a bartender
# cast show by show belongs in Staffing, where one shift can cover two
# shows in a row and hours and tips are paid together. The offer is made
# only to an organization on Pro that is not using Staffing, and never on
# Producer. "Keep casting it" is remembered, so it is not made again.
#
# Moving a role makes its people staff, turns the coming dates' cast into
# shifts, and takes the role off the productions. Past dates keep who was
# cast. Nobody is notified: the shifts sit in weeks nobody has published.
class StaffingOffer
  # Role names that are a job at the venue, not a part in the show
  NAMES = [ "bartender", "barback", "bar staff", "bar", "server", "usher", "door", "door person", "door staff", "box office",
            "house manager", "front of house", "security", "coat check", "greeter", "ticket taker" ].freeze

  Offer = Struct.new(:name, :key, :productions, keyword_init: true)
  Moved = Struct.new(:shifts, :people, :first_date, keyword_init: true)

  attr_reader :organization

  def initialize(organization)
    @organization = organization
  end

  # On Pro, with nothing in Staffing yet: no roles there, no shifts, nobody
  # on staff. Having opened the section is not using it.
  def applies?
    organization.on_paid_plan? && organization.feature_available?(:staffing) &&
      !organization.house_roles.exists? && !organization.shifts.exists? && !organization.organization_staff_members.exists?
  end

  # The roles worth offering, the one in the most productions first
  def offers
    return [] unless applies?

    roles.group_by { |role| key(role.name) }.except(*organization.staffing_offers_kept).map do |key, same|
      Offer.new(name: same.first.name.strip, key: key, productions: same.map(&:production_id).uniq.size)
    end.sort_by { |offer| [ -offer.productions, offer.key ] }
  end

  def offer(key) = offers.find { |one| one.key == key.to_s }

  def keep!(key)
    organization.update!(staffing_offers_kept: (organization.staffing_offers_kept + [ key.to_s ]).uniq)
  end

  def move!(key)
    offer = offer(key) or return nil
    mine = roles.select { |role| self.key(role.name) == offer.key }
    moved = Moved.new(shifts: 0, people: Set.new)
    Shift.transaction do
      house = organization.house_roles.active.find_by("lower(name) = ?", offer.key) ||
              organization.house_roles.create!(name: offer.name, role_type: :show_specific, include_in_role_call: false,
                                               position: (organization.house_roles.maximum(:position) || 0) + 1)
      coming = ShowPersonRoleAssignment.where(role_id: mine.map(&:id)).joins(:show).merge(Show.where("date_and_time >= ?", Time.current).where(canceled: [ false, nil ]))
      coming.where(assignable_type: "Person").includes(:show, :role).group_by(&:show).each do |show, held|
        people = Person.where(id: held.map(&:assignable_id)).to_a
        shift = organization.shifts.find_or_initialize_by(house_role: house, source: show, starts_at: show.date_and_time, ends_at: show.ends_at)
        shift.required_count = [ held.map(&:role).uniq.sum(&:quantity), people.size, 1 ].max if shift.new_record?
        shift.save!
        people.each_with_index do |person, index|
          staff!(person, house)
          shift.shift_assignments.find_or_create_by!(person: person) { |one| one.position = index + 1 }
          moved.people << person.id
        end
        moved.shifts += 1
        moved.first_date ||= show.date_and_time
        moved.first_date = [ moved.first_date, show.date_and_time ].min
      end
      take_off!(mine)
    end
    moved
  end

  def key(name) = name.to_s.squish.downcase

  private

  def roles
    @roles ||= Role.where(production: organization.productions.castable.where(archived_at: nil))
                   .where("lower(btrim(roles.name)) IN (?)", NAMES).where.not(category: Role::BREAK_CATEGORY).includes(:production).to_a
  end

  def staff!(person, house)
    organization.people << person unless organization.people.exists?(person.id)
    member = organization.organization_staff_members.find_or_initialize_by(person: person)
    member.save! if member.new_record?
    member.staff_role_qualifications.find_or_create_by!(house_role: house) { |one| one.hourly_rate_cents = house.default_hourly_rate_cents }
  end

  # The role leaves the productions and the coming dates. A past date that
  # read the production's roles gets its own copy first, so who was cast
  # then stays on its page.
  def take_off!(mine)
    shared = mine.select { |role| role.show_id.nil? }
    Show.where(id: ShowPersonRoleAssignment.where(role_id: shared.map(&:id)).select(:show_id)).where("date_and_time < ?", Time.current)
        .find_each { |show| show.ensure_custom_running_order! unless show.use_custom_roles? }
    shared.each(&:destroy!)
    Role.where(id: mine.filter_map { |role| role.id if role.show_id })
        .where(show_id: Show.where("date_and_time >= ?", Time.current).select(:id)).find_each(&:destroy!)
  end
end
