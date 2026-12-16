# frozen_string_literal: true

module Manage
  class LocationsController < Manage::ManageController
    before_action :set_location, only: %i[ show update change_venue request_correction destroy cannot_delete archive restore ]
    before_action :ensure_user_is_global_manager, except: %i[index show]

    def index
      # Redirect to organization settings page with locations tab
      redirect_to section_manage_organization_path(Current.organization, section: "locations")
    end

    def show
      @spaces = @location.location_spaces.by_name
      @is_owner = Current.organization.owned_by?(Current.user)
      @role = Current.user.organization_roles.find_by(organization: Current.organization)&.company_role
    end

    # What the window that adds a location sends (shared/_venue_finder): a
    # venue from the list (venue_id) or a new place's name and address
    # (place), the rooms, notes, and whether it's the default.
    def create
      @location = location_here || Current.organization.locations.new
      added = @location.new_record?
      Location.transaction do
        @location.restore! if @location.persisted?
        @location.assign_attributes(params.permit(:notes).compact_blank.merge(@location.new_record? ? chosen_place : {}))
        @location.default = true if params[:default] == "1"
        @location.save!
        add_rooms(Array(params[:rooms]), fresh: added)
      end
      expire_locations_cache
      render json: in_a_picker(@location), status: :created
    rescue ActiveRecord::RecordInvalid => e
      render json: { errors: { base: e.record.errors.map(&:message).first(1) } }, status: :unprocessable_content
    end

    # What is the organization's own: its notes, whether it's the default, and
    # someone's home's name and address. A shared venue's are CocoScout's.
    def update
      allowed = %i[notes default] + (@location.home? ? Venue::PLACE_FIELDS.map(&:to_sym) : [])
      if @location.update(params.expect(location: allowed))
        expire_locations_cache
        redirect_to manage_location_path(@location), notice: "#{@location.name} was saved.", status: :see_other
      else
        redirect_to manage_location_path(@location), alert: @location.errors.full_messages.to_sentence, status: :see_other
      end
    end

    # This location is at another venue: its shows, rooms, and notes stay.
    def change_venue
      @location.assign_attributes(chosen_place)
      other = Current.organization.locations.where.not(id: @location.id).find_by(venue: @location.venue) if params[:venue_id].present?
      return render(json: { errors: { base: "#{other.name} is already one of your locations#{' (archived)' if other.archived?}." } }, status: :unprocessable_content) if other

      @location.save!
      expire_locations_cache
      flash[:notice] = "This location is now at #{@location.name}."
      render json: { id: @location.id, name: @location.name, path: manage_location_path(@location) }
    rescue ActiveRecord::RecordInvalid => e
      render json: { errors: { base: e.record.errors.map(&:message).first(1) } }, status: :unprocessable_content
    end

    def request_correction
      correction = @location.venue.venue_corrections.new(note: params[:note], organization: Current.organization, user: Current.user)
      if correction.save
        redirect_to manage_location_path(@location), notice: "Your request was sent to CocoScout.", status: :see_other
      else
        redirect_to manage_location_path(@location), alert: correction.errors.map(&:message).first, status: :see_other
      end
    end

    def destroy
      if @location.has_any_events?
        redirect_to cannot_delete_manage_location_path(@location)
      else
        @location.destroy!
        expire_locations_cache
        redirect_to section_manage_organization_path(Current.organization, section: "locations"),
                    notice: "Location was successfully deleted", status: :see_other
      end
    end

    def cannot_delete
      # Renders the cannot_delete view
    end

    # Out of the locations list and every picker; everything that already
    # points at it is untouched. The default passes to another location.
    def archive
      was_default = @location.default?
      @location.archive!
      expire_locations_cache
      new_default = was_default ? Current.organization.locations.active.find_by(default: true) : nil
      notice = "#{@location.name} was archived."
      notice += " #{new_default.name} is now the default location." if new_default
      redirect_to section_manage_organization_path(Current.organization, section: "locations"),
                  notice: notice, status: :see_other
    end

    def restore
      @location.restore!
      expire_locations_cache
      redirect_to manage_location_path(@location), notice: "#{@location.name} was restored.", status: :see_other
    end

    private

    def set_location
      # Scoped: a bare find let a manager in any org view, edit or delete
      # another org's venue.
      @location = Current.organization.locations.find(params.expect(:id))
    end

    # The venue chosen from the list, or the new place's name and address.
    def chosen_place
      return { venue: Venue.shared.find(params.expect(:venue_id)) } if params[:venue_id].present?

      params.expect(place: Venue::PLACE_FIELDS.map(&:to_sym) + [ :private_home ]).to_h
    end

    # The location the organization already has at that venue, even archived:
    # adding it again brings it back.
    def location_here
      Current.organization.locations.order(Arel.sql("archived_at IS NOT NULL"), :id).find_by(venue_id: params[:venue_id]) if params[:venue_id].present?
    end

    # A new location's first room is the one every location is given, so the
    # first room chosen takes its place.
    def add_rooms(names, fresh:)
      spare = @location.location_spaces.first if fresh
      names.map { |name| name.to_s.squish.first(80) }.compact_blank.uniq(&:downcase).each do |name|
        next if @location.location_spaces.reload.any? { |room| room.name.casecmp?(name) }

        spare ? spare.update!(name: name) : @location.location_spaces.create!(name: name)
        spare = nil
      end
    end

    # What a form's location picker needs to offer it. Its rooms are listed
    # only where there are two or more (Location#several_rooms?).
    def in_a_picker(location)
      rooms = location.location_spaces.reload.by_name
      { id: location.id, name: location.name, path: manage_location_path(location), rooms: rooms.many? ? rooms.map { |room| { id: room.id, name: room.name } } : [] }
    end

    def fetch_locations
      Rails.cache.fetch(locations_cache_key, expires_in: 10.minutes) do
        Current.organization.locations.active.order(:created_at).to_a
      end
    end

    def locations_cache_key
      max_updated = Current.organization.locations.maximum(:updated_at)
      [ "locations_v1", Current.organization.id, max_updated ]
    end

    def expire_locations_cache
      Rails.cache.delete(locations_cache_key)
    end
  end
end
