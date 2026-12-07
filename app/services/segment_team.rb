# frozen_string_literal: true

# The organization's own people, for the rule "Is in your cast, crew, or
# staff" (SegmentQuery): one relation of Person, never a list in memory.
#
#   cast   in a talent pool of one of the organization's productions, or
#          cast in one of its dates
#   staff  on the staff list and not archived, scheduled for a shift, or on
#          the team that runs the organization. Crew are Staffing's, so
#          they are here too.
class SegmentTeam
  def initialize(organization)
    @organization = organization
  end

  def people(who = "any")
    case who.to_s
    when "cast" then cast
    when "staff" then staff
    else Person.where(id: cast.select(:id)).or(Person.where(id: staff.select(:id)))
    end
  end

  def cast
    productions = @organization.productions.select(:id)
    pools = TalentPoolMembership.where(member_type: "Person", talent_pool_id: TalentPool.where(production_id: productions).select(:id))
    assigned = ShowPersonRoleAssignment.where(assignable_type: "Person", show_id: Show.where(production_id: productions).select(:id))
    Person.where(id: pools.select(:member_id)).or(Person.where(id: assigned.select(:assignable_id)))
  end

  def staff
    listed = @organization.organization_staff_members.where(archived_at: nil)
    shifts = ShiftAssignment.where(shift_id: @organization.shifts.select(:id))
    roles = OrganizationRole.where(organization_id: @organization.id)
    Person.where(id: listed.select(:person_id))
          .or(Person.where(id: shifts.select(:person_id)))
          .or(Person.where(id: roles.where.not(person_id: nil).select(:person_id)))
          .or(Person.where(user_id: roles.select(:user_id)))
  end
end
