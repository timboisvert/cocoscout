# frozen_string_literal: true

# Service object for handling all directory query logic
# Centralizes filtering, searching, sorting, and segmentation
class DirectoryQueryService
  attr_reader :params, :organization, :production, :accessible_production_ids

  def initialize(params, organization, production = nil, accessible_production_ids: nil)
    @params = params
    @organization = organization
    @production = production
    @accessible_production_ids = accessible_production_ids
  end

  def call
    people = base_people_query

    # Apply filters
    people = apply_scope_filter(people)
    people = apply_search(people)

    # Apply sorting
    apply_sort(people)
  end

  private

  def base_people_query
    scope = organization.people
    if accessible_production_ids
      # Include people from talent pools owned by or shared with accessible productions
      owned_ids = TalentPool.where(production_id: accessible_production_ids).pluck(:id)
      shared_ids = TalentPoolShare.where(production_id: accessible_production_ids).pluck(:talent_pool_id)
      pool_ids = (owned_ids + shared_ids).uniq
      scope.where(id: TalentPoolMembership.where(talent_pool_id: pool_ids, member_type: "Person").select(:member_id))
    else
      scope
    end
  end

  def apply_scope_filter(people)
    case params[:filter]
    when "talent_pools"
      if params[:talent_pool_id].present?
        # Filter to a specific talent pool
        people = people.joins(:talent_pools)
                       .where(talent_pools: { id: params[:talent_pool_id] })
                       .distinct
      else
        # Show people in any talent pool
        people = people.joins(:talent_pools).distinct
      end
    when "everyone"
      # No additional filtering
    end

    people
  end

  def apply_search(people)
    return people if params[:q].blank?

    query = "%#{params[:q].downcase}%"
    people.where("LOWER(people.name) LIKE ? OR LOWER(people.email) LIKE ?", query, query)
  end

  def apply_sort(relation)
    case params[:order]
    when "newest"
      relation.order(created_at: :desc)
    when "oldest"
      relation.order(created_at: :asc)
    else # "alphabetical"
      relation.order(name: :asc)
    end
  end
end
