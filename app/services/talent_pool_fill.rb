# frozen_string_literal: true

# Keeps a pool that fills itself true: everyone in the organization who does
# any of the pool's "does" and is good for all of its "good for", less the
# people taken out of it. Runs whenever someone's labels or the pool's change.
class TalentPoolFill
  def self.refill_for(organization) = organization.talent_pools.in_use.where(fills_itself: true).find_each { |pool| new(pool).call }

  def initialize(pool)
    @pool = pool
  end

  def call
    return unless @pool.fills_itself?

    wanted = matching_ids - @pool.talent_pool_left_outs.pluck(:person_id)
    current = @pool.talent_pool_memberships.where(member_type: "Person").pluck(:member_id)
    gone = current - wanted
    joined = wanted - current

    TalentPool.transaction do
      @pool.talent_pool_memberships.where(member_type: "Person", member_id: gone).delete_all if gone.any?
      add(joined) if joined.any?
      @pool.touch if gone.any? || joined.any?
    end
    ask_to_sign(joined) if joined.any?
  end

  # Everyone who matches, the ones taken out included.
  def matching_ids = self.class.matching(@pool.organization, @pool.casting_labels.to_a).pluck(:id)

  # Nobody matches a pool that looks for nothing.
  def self.matching(organization, labels)
    does, good_for = labels.partition { |label| label.kind == CastingLabel::DOES }
    return Person.none if labels.empty?

    people = organization.people
    people = people.where(id: PersonCastingLabel.where(casting_label_id: does.map(&:id)).select(:person_id)) if does.any?
    good_for.each { |label| people = people.where(id: PersonCastingLabel.where(casting_label_id: label.id).select(:person_id)) }
    people
  end

  private

  def add(person_ids)
    now = Time.current
    TalentPoolMembership.insert_all(person_ids.map do |id|
      { talent_pool_id: @pool.id, member_type: "Person", member_id: id, created_at: now, updated_at: now }
    end)
  end

  # The same agreement request a person added by hand is sent
  # (TalentPoolMembership), off the page.
  def ask_to_sign(person_ids)
    return unless @pool.all_productions.where(agreement_required: true, agreement_auto_send: true).exists?

    TalentPoolAgreementsJob.perform_later(@pool.id, person_ids)
  end
end
