# frozen_string_literal: true

module Superadmin
  # Shared venues (Tim, 2026-12-16): the ones that might be the same place,
  # the joins and their Undo, the corrections people requested, and each
  # venue's own page. Only CocoScout corrects or joins a venue. Nothing here
  # asks anyone to review every venue: a pair shows up when it looks like a
  # double, and the rest is for looking something up.
  class VenuesController < FinancesController
    VIEWS = %w[same joined corrections all].freeze

    before_action :set_venue, only: %i[show update join move]

    def index
      @view = params[:view].presence_in(VIEWS) || "same"
      @pairs = VenueLookalike.waiting.order(:kind, :id).select { |pair| pair.first && pair.second }.reverse
      @corrections = VenueCorrection.waiting.includes(:venue, :organization, user: :default_person).order(:created_at).to_a
      case @view
      when "same" then @use = VenueUse.new(@pairs.reject(&:room?).flat_map { |pair| [ pair.first_id, pair.second_id ] })
      when "joined" then @joins = joins_to_show
      when "all" then list_all
      end
    end

    def show
      @use = VenueUse.new([ @venue.id ])[@venue.id]
      @locations = @venue.locations.not_joined.includes(:organization, :location_spaces).sort_by { |location| location.organization.name.downcase }
      @show_counts = Show.where(location_id: @locations.map(&:id)).group(:location_id).count
      @mics = @venue.mics.order(:name).to_a
      @outside_shows = @venue.outside_shows.order(starts_at: :desc).limit(100).to_a
      @corrections = @venue.venue_corrections.waiting.includes(:organization, user: :default_person).order(:created_at)
      @other = Venue.shared.where.not(id: @venue.id).find_by(id: params[:with]) unless @venue.private_home?
      @other_use = VenueUse.new([ @other.id ])[@other.id] if @other
    end

    # What a name finds, for choosing the venue to join with or move to.
    def search
      venues = VenueSearch.new(params[:q]).results.reject { |venue| venue.id == params[:except].to_i }
      render json: { venues: venues.map { |venue| { id: venue.id, name: venue.name, address: venue.address_line, path: superadmin_venue_path(params[:except].to_i, with: venue.id) } } }
    end

    def update
      Venue.transaction do
        @venue.update!(venue_params)
        rename_rooms
      end
      redirect_to superadmin_venue_path(@venue), notice: "#{@venue.name} was saved.", status: :see_other
    rescue ActiveRecord::RecordInvalid => e
      redirect_to superadmin_venue_path(@venue), alert: e.record.errors.full_messages.to_sentence, status: :see_other
    end

    # "Different" is never asked again; "same" joins them.
    def answer
      pair = VenueLookalike.waiting.find(params[:id])
      if params[:answer] == "different"
        pair.answer!("different", by: Current.user)
        redirect_to superadmin_venues_path, notice: "#{pair.first.name} and #{pair.second.name} stay as two #{pair.room? ? 'rooms' : 'venues'}.", status: :see_other
      else
        kept, gone = [ pair.first, pair.second ].partition { |one| one.id == params.expect(:keep).to_i }.map(&:first)
        raise VenueMerge::Refused, "Choose which one everyone should see." if kept.nil? || gone.nil?

        VenueLookalike.transaction do
          (pair.room? ? VenueRoomMerge : VenueMerge).new(gone, into: kept, by: Current.user).call
          VenueLookalike.where(id: pair.id).first_or_initialize(pair.slice(:kind, :first_id, :second_id, :reason)).answer!("same", by: Current.user)
        end
        redirect_to superadmin_venues_path, notice: "#{gone.name} is now part of #{kept.name}.", status: :see_other
      end
    rescue VenueMerge::Refused => e
      redirect_to superadmin_venues_path, alert: e.message, status: :see_other
    end

    # Join with another venue, from a venue's own page.
    def join
      other = Venue.shared.find(params.expect(:other_id))
      kept, gone = params[:keep].to_i == other.id ? [ other, @venue ] : [ @venue, other ]
      VenueMerge.new(gone, into: kept, by: Current.user).call
      redirect_to superadmin_venue_path(kept), notice: "#{gone.name} is now part of #{kept.name}.", status: :see_other
    rescue VenueMerge::Refused => e
      redirect_to superadmin_venue_path(@venue), alert: e.message, status: :see_other
    end

    # A whole list row: the joins made when venues became shared are one row
    # for each venue, and come apart together.
    def undo
      join = VenueJoin.standing.find(params[:id])
      name = join.kept.name
      VenueJoin.transaction { same_row_as(join).each { |one| one.undo!(by: Current.user) } }
      redirect_to superadmin_venues_path(view: "joined"), notice: "Undone. What was joined into #{name} is separate again.", status: :see_other
    rescue VenueMerge::Refused => e
      redirect_to superadmin_venues_path(view: "joined"), alert: e.message, status: :see_other
    end

    # One organization's location, open mic, or performer's show is at
    # another venue after all.
    def move
      to = Venue.shared.find(params.expect(:to_id))
      item = { "location" => @venue.locations.not_joined, "mic" => @venue.mics, "outside_show" => @venue.outside_shows }.fetch(params.expect(:what)).find(params.expect(:item_id))
      if item.is_a?(Location) && item.organization.locations.where.not(id: item.id).exists?(venue_id: to.id)
        return redirect_to superadmin_venue_path(@venue), alert: "#{item.organization.name} already has a location at #{to.name}.", status: :see_other
      end

      item.update!(venue: to)
      redirect_to superadmin_venue_path(@venue), notice: "#{item.is_a?(Location) ? item.organization.name : item.name} is now at #{to.name}.", status: :see_other
    rescue ActiveRecord::RecordInvalid => e
      redirect_to superadmin_venue_path(@venue), alert: e.record.errors.full_messages.to_sentence, status: :see_other
    end

    def correction_done
      correction = VenueCorrection.waiting.find(params[:id])
      correction.update!(answered_at: Time.current, answered_by: Current.user)
      redirect_back_or_to superadmin_venues_path(view: "corrections"), notice: "Marked as done.", status: :see_other
    end

    private

    # A venue that was joined into another opens the one it is part of.
    def set_venue
      @venue = Venue.find(params[:id])
      return unless @venue.joined_into_id

      @venue = @venue.joined_into while @venue.joined_into
      redirect_to superadmin_venue_path(@venue)
    end

    def venue_params
      given = params.expect(venue: %i[name address1 address2 city state postal_code neighborhood also_called seen_by phone website google_place_id])
      %i[phone website google_place_id].each { |key| given[key] = given[key].to_s.squish.presence if given.key?(key) }
      given[:also_called] = given[:also_called].to_s.lines.map(&:squish).compact_blank.uniq(&:downcase).reject { |name| name.casecmp?(given[:name].to_s.squish) } if given.key?(:also_called)
      seen_by = given.delete(:seen_by)
      # Only a place one organization uses, and no open mic or performer
      # does, can be a home.
      if seen_by == "organization" && VenueUse.new([ @venue.id ])[@venue.id].then { |use| use.organizations > 1 || use.mics.positive? || use.added.positive? }
        @venue.errors.add(:base, "More than one organization, an open mic, or a performer uses this venue, so it stays visible to everyone")
        raise ActiveRecord::RecordInvalid, @venue
      end
      given[:private_home] = seen_by == "organization" if seen_by
      given
    end

    def rename_rooms
      @venue.venue_rooms.in_use.each do |room|
        name = params.dig(:rooms, room.id.to_s).to_s.squish
        room.update!(name: name) if name.present? && name != room.name
      end
    end

    # [ [ the joins of one row ] ], newest first.
    def joins_to_show
      joins = VenueJoin.standing.includes(joined_by: :default_person).order(id: :desc).select(&:kept)
      joins.group_by { |join| join.automatic? ? [ :shared, join.kept_id ] : join.id }.values
    end

    def same_row_as(join)
      return [ join ] unless join.automatic?

      VenueJoin.standing.where(automatic: true, kind: join.kind, kept_id: join.kept_id).order(id: :desc).to_a
    end

    def list_all
      venues = Venue.in_use
      if params[:search].present?
        like = "%#{Venue.sanitize_sql_like(params[:search].to_s.squish.downcase)}%"
        venues = venues.where("LOWER(name) LIKE :like OR LOWER(ARRAY_TO_STRING(also_called, ' ')) LIKE :like OR LOWER(address1) LIKE :like OR LOWER(city) LIKE :like", like: like)
      end
      @pagy, @venues = pagy(venues.order(Arel.sql("LOWER(venues.name)"), :id), limit: 50)
      @use = VenueUse.new(@venues.map(&:id))
    end
  end
end
