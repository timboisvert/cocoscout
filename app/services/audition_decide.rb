# frozen_string_literal: true

# Saves what was decided about one person in one audition (1.5.3, Tim
# 2026-12-19): What they do and Good for, the talent pools they go in (the
# organization's or any production's), the dates and parts they are cast
# in, or Not this time. Pools and the cast page change at once; the person
# hears only from Notify, so a change to the news means notifying again.
#
#   AuditionDecide.new(audition, person, by: user).save!(does:, good_for:, pool_ids:, casts: [[show_id, role_id]], not_this_time:)
class AuditionDecide
  Result = Data.define(:decision, :skipped)

  def initialize(audition, person, by:)
    @audition = audition
    @person = person
    @by = by
    @organization = audition.organization
  end

  # does / good_for: nil leaves that list alone. Returns the decision and the
  # casts it could not make (a part already full on that date).
  def save!(pool_ids: [], casts: [], not_this_time: false, does: nil, good_for: nil)
    skipped = []
    decision = nil
    AuditionDecision.transaction do
      CastingLabels.new(@organization).set!(@person, does: does, good_for: good_for) unless does.nil? && good_for.nil?

      decision = AuditionDecision.find_or_initialize_by(audition_cycle: @audition, person: @person)
      before = news_of(decision)
      decision.outcome = not_this_time ? "not_this_time" : "chosen"
      decision.decided_by = @by
      decision.save!

      pools = not_this_time ? TalentPool.none : TalentPool.in_use.where(organization: @organization, id: pool_ids)
      set_pools(decision, pools.to_a)
      skipped = set_casts(decision, not_this_time ? [] : casts)

      decision.reload
      decision.update!(notified_at: nil) if decision.notified_at && news_of(decision) != before
    end
    Result.new(decision: decision, skipped: skipped)
  end

  # Takes the decision back: the pools and dates it added are taken away too.
  def undo!
    decision = AuditionDecision.find_by(audition_cycle: @audition, person: @person)
    return unless decision

    AuditionDecision.transaction do
      set_pools(decision, [])
      set_casts(decision, [])
      decision.destroy!
    end
  end

  private

  def news_of(decision)
    return nil unless decision.persisted?

    [ decision.outcome, decision.audition_decision_pools.pluck(:talent_pool_id).sort, decision.audition_decision_casts.pluck(:show_id, :role_id).sort ]
  end

  def set_pools(decision, pools)
    had = decision.audition_decision_pools.includes(:talent_pool).to_a
    had.reject { |row| pools.include?(row.talent_pool) }.each do |row|
      row.talent_pool.remove!(@person) unless row.talent_pool.fills_itself?
      row.destroy!
    end
    (pools - had.map(&:talent_pool)).each do |pool|
      pool.add!(@person)
      decision.audition_decision_pools.create!(talent_pool: pool)
    end
  end

  # casts: [[show_id, role_id]]. A date and part chosen is a
  # ShowPersonRoleAssignment, as the cast page makes it; one taken off is
  # taken off the cast too.
  def set_casts(decision, casts)
    wanted = casts.map { |show_id, role_id| [ show_id.to_i, role_id.to_i ] }.uniq
    decision.audition_decision_casts.each do |row|
      next if wanted.include?([ row.show_id, row.role_id ])

      ShowPersonRoleAssignment.where(show_id: row.show_id, role_id: row.role_id, assignable_type: "Person", assignable_id: @person.id).destroy_all
      row.destroy!
    end
    had = decision.audition_decision_casts.reload.pluck(:show_id, :role_id)
    skipped = []
    (wanted - had).each do |show_id, role_id|
      show = Show.joins(:production).where(productions: { organization_id: @organization.id }).find(show_id)
      role = show.available_roles.find { |r| r.id == role_id }
      next skipped << [ show, nil ] unless role

      unless show.show_person_role_assignments.exists?(assignable: @person, role: role)
        next skipped << [ show, role ] if role.fully_filled?(show)

        show.show_person_role_assignments.create!(assignable: @person, role: role)
      end
      decision.audition_decision_casts.create!(show: show, role: role)
    end
    skipped
  end
end
