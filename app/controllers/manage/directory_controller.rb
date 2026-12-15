# frozen_string_literal: true

require "ostruct"

module Manage
  class DirectoryController < Manage::ManageController
    def index
      # Get filter params (prioritize params, fall back to session, then defaults)
      @sort = params[:sort] || session[:directory_sort] || "name_asc"
      # A phone opens on the list, with each person's ways to reach them (V1.1
      # plan §4); the choice is remembered like any other.
      @show = params[:show] || session[:directory_show] || (request.user_agent.to_s.match?(/iPhone|Android|Mobile/) ? "list" : "tiles")
      @filter = params[:filter] || session[:directory_filter] || "talent_pools"
      @search = params[:q] || ""
      @talent_pool_id = params[:talent_pool_id]

      # Validate values
      @show = "tiles" unless %w[tiles list].include?(@show)
      @filter = "talent_pools" unless %w[talent_pools everyone].include?(@filter)
      @sort = "name_asc" unless %w[name_asc name_desc date_asc date_desc].include?(@sort)

      # Load talent pools for the filter dropdown, scoped to user's accessible productions
      # A production that has received a share from another pool doesn't use its own pool
      # So exclude pools belonging to productions that have received a share
      productions_receiving_shares = TalentPoolShare.pluck(:production_id)
      accessible_production_ids = Current.user.accessible_productions.pluck(:id)

      # Only include pools for productions that have shows, or pools shared across productions
      productions_with_shows_ids = Show.where(production_id: accessible_production_ids).distinct.pluck(:production_id)
      shared_pool_ids = TalentPoolShare.pluck(:talent_pool_id).presence || [ -1 ]

      @talent_pools = TalentPool.joins(:production)
                                .includes(:production, :shared_productions)
                                .where(productions: { organization_id: Current.organization.id, id: accessible_production_ids })
                                .where.not(production_id: productions_receiving_shares)
                                .where("talent_pools.production_id IN (?) OR talent_pools.id IN (?)", productions_with_shows_ids.presence || [ -1 ], shared_pool_ids)
                                .distinct
                                .order("productions.name ASC")

      # Validate talent_pool_id if provided
      @talent_pool_id = nil unless @talent_pool_id.blank? || @talent_pools.exists?(id: @talent_pool_id)

      # Save to session (except search - that's transient)
      session[:directory_sort] = @sort
      session[:directory_show] = @show
      session[:directory_filter] = @filter

      # Use service to build queries
      # For users without manager/viewer default role, scope to their accessible productions
      accessible_prod_ids = unless %w[manager viewer].include?(Current.user.default_role)
        Current.user.accessible_productions.pluck(:id)
      end

      query_service = DirectoryQueryService.new(
        {
          sort: @sort,
          filter: @filter,
          q: @search,
          talent_pool_id: @talent_pool_id
        },
        Current.organization,
        Current.production,
        accessible_production_ids: accessible_prod_ids
      )

      people = query_service.call

      # ID-based pagination
      # Step 1: Get IDs and sort fields only (lightweight query)
      people_data = people.pluck(:id, :name, :created_at)
                          .map { |id, name, created_at| { id: id, name: name, created_at: created_at } }

      all_entries_data = people_data

      # Step 2: Sort in memory
      all_entries_data.sort_by! do |entry|
        case @sort
        when "name_asc"
          entry[:name].downcase
        when "name_desc"
          [ -1, entry[:name].downcase ]
        when "date_asc"
          entry[:created_at].to_i
        when "date_desc"
          -entry[:created_at].to_i
        end
      end

      # Reverse for descending name sort
      all_entries_data.reverse! if @sort == "name_desc"

      # Step 3: Paginate
      limit_per_page = 30
      page = (params[:page] || 1).to_i
      total_count = all_entries_data.length
      offset = (page - 1) * limit_per_page

      paginated_data = all_entries_data[offset, limit_per_page] || []

      # Step 4: Load full records with eager loading for just the paginated IDs
      person_ids = paginated_data.map { |e| e[:id] }

      loaded_people = Person
                      .includes(profile_headshots: { image_attachment: :blob })
                      .where(id: person_ids)
                      .index_by(&:id)

      # Step 5: Reconstruct entries in sorted order
      @entries = paginated_data.map { |entry_data| loaded_people[entry_data[:id]] }.compact

      # Create pagy-like object for pagination UI
      @pagy = OpenStruct.new(
        page: page,
        pages: (total_count.to_f / limit_per_page).ceil,
        count: total_count,
        limit: limit_per_page
      )

      # Calculate proper entity counts
      @people_count = people_data.count

      # Handle pagination with Turbo Streams for infinite scroll
      respond_to do |format|
        format.html # Normal page load
        format.turbo_stream # Infinite scroll requests
      end
    end

    private

    def email_draft_params
      params.require(:email_draft).permit(:title, :body)
    end
  end
end
