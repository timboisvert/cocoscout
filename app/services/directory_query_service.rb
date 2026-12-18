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
      # Everyone the productions they can open cast from
      scope.where(id: CastFrom.person_ids(accessible_production_ids))
    else
      scope
    end
  end

  def apply_scope_filter(people)
    case params[:filter]
    when "talent_pools"
      if params[:talent_pool_id].present?
        # Filter to a specific talent pool
        people = people.where(id: TalentPoolMembership.where(member_type: "Person", talent_pool_id: params[:talent_pool_id]).select(:member_id))
      else
        # Show people in any talent pool
        people = people.where(id: TalentPoolMembership.where(member_type: "Person", talent_pool_id: organization.talent_pools.in_use.select(:id)).select(:member_id))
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
