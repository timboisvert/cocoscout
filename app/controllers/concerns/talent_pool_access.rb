# frozen_string_literal: true

# Who sees and who changes a talent pool (Tim, 2026-12-16). A pool more than
# one production can use is the owner's and managers' to change, with anyone
# whose role manages Casting. One that only a single production can use is
# that production's team's as well.
module TalentPoolAccess
  extend ActiveSupport::Concern

  included do
    helper_method :can_change_shared_pools?, :can_change_pool?, :can_set_labels?, :can_create_pool?, :managed_production_ids
  end

  private

  def can_change_shared_pools?
    return @can_change_shared_pools if defined?(@can_change_shared_pools)

    @can_change_shared_pools = OrganizationAccess.allows?(Current.user, Current.organization, :casting, :manage) &&
                               (Current.user.superadmin? || Current.organization.manageable_by?(Current.user) ||
                                OrganizationAccess.role_level_for_controller(Current.user, Current.organization, "manage/talent_pools") == "manage")
  end

  def can_change_pool?(pool)
    can_change_shared_pools? || (production_ids = only_production_of(pool)).present? && managed_production_ids.include?(production_ids.first)
  end

  # What someone does and is good for feeds every pool that fills itself, so
  # it's set by whoever casts anything here.
  def can_set_labels? = can_change_shared_pools? || managed_production_ids.any?

  def can_create_pool? = can_change_shared_pools? || managed_production_ids.any?

  # The one production that can use a pool, when there is just one.
  def only_production_of(pool)
    return [ pool.production_id ] if pool.own?
    return [] if pool.any_production?

    ids = pool.talent_pool_productions.pluck(:production_id)
    ids.one? ? ids : []
  end

  def managed_production_ids
    @managed_production_ids ||= Current.user.accessible_productions.select { |production| Current.user.manager_for_production?(production) }.map(&:id)
  end

  # The pools this person sees: the organization's for any production, and
  # what's kept for the productions they can open.
  def visible_pools
    pools = Current.organization.talent_pools.in_use
    return pools if can_change_shared_pools?

    ids = Current.user.accessible_productions.map(&:id)
    pools.where(production_id: nil, any_production: true)
         .or(pools.where(production_id: ids))
         .or(pools.where(production_id: nil, id: TalentPoolProduction.where(production_id: ids).select(:talent_pool_id)))
  end

  # The pools Talent pools lists, and Casting's front page counts: in use,
  # and a production's own only when someone is in it and the production is
  # running. Counts are people in each, by pool id.
  def listed_pools
    pools = visible_pools.includes(:production).to_a
    counts = TalentPoolMembership.where(talent_pool_id: pools.map(&:id), member_type: "Person").group(:talent_pool_id).count
    listed = pools.select { |pool| !pool.own? || (counts[pool.id].to_i.positive? && pool.production.type_in_house? && pool.production.archived_at.nil?) }
    [ listed, counts ]
  end

  def no_pool_access
    redirect_to manage_casting_talent_pools_path, alert: "Only your organization’s owner and managers can change a talent pool that several productions use."
  end
end
