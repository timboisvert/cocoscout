# frozen_string_literal: true

# Who can be cast on a date: anyone in Contacts, in one of the organization's
# talent pools, or signed up for that date. Being in a pool or signing up
# doesn't put someone in Contacts, so each is asked for.
module CastablePeople
  private

  def castable_people(show)
    in_pools = TalentPoolMembership.where(member_type: "Person", talent_pool_id: Current.organization.talent_pools.select(:id)).select(:member_id)
    signed_up = show.sign_up_registrations.filter_map(&:person_id)
    Person.where(id: Current.organization.people.select(:id)).or(Person.where(id: in_pools)).or(Person.where(id: signed_up))
  end
end
