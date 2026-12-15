# frozen_string_literal: true

class PublicProfilesController < ApplicationController
  skip_before_action :require_authentication
  before_action :resume_session_if_present
  before_action :find_entity, only: %i[show]
  before_action :find_production, only: %i[production_show]

  def show
    # Check if profile is enabled
    if @person
      # Turned off, or with nothing on it but a name (PublicProfile). Its
      # owner is told which; everyone else that there is no profile here.
      @own_page = Current.user.present? && Current.user.people.exists?(id: @person.id)
      @public_profile = PublicProfile.new(@person)
      return not_found(:profile) unless @public_profile.open?
    elsif !@production.public_profile_enabled
      return not_found
    end

    # Render appropriate template with HTTP caching
    if @person
      # A person's page is built on every visit and never stored by anything
      # in between: it lists the dates they are cast in and what tickets cost
      # today, which change without the person changing, and its owner sees
      # an edit link that nobody else should.
      @coming_dates = ProfileComingDates.for(@person)
      render "public_profiles/person"
    else
      # HTTP caching for production profile
      fresh_when etag: @production.public_profile_etag,
                 last_modified: @production.public_profile_last_modified,
                 public: true
      return if request.fresh?(response)

      # Production - get publicly visible upcoming shows (only if feature enabled)
      if @production.show_upcoming_events?
        @upcoming_shows = @production.publicly_visible_upcoming_shows.sort_by(&:date_and_time)
      else
        @upcoming_shows = []
      end

      # Get cast members if feature enabled
      if @production.show_cast_members?
        @cast_members = @production.public_cast_members
      else
        @cast_members = []
      end

      render "public_profiles/production"
    end
  end

  # The résumé a performer's profile makes (ProfileResumePdf): open to anyone
  # while their public profile is, and to the performer themself either way.
  # There is none when the performer keeps résumés off their public profile,
  # or has no credit, training, or skill to put on one.
  def resume
    person = Person.find_by(public_key: params[:public_key])
    unless person
      moved = holder_of_old_address(Person, params[:public_key])
      return redirect_to(public_profile_resume_path(moved.public_key), status: :moved_permanently) if moved

      return not_found
    end

    own = Current.user.present? && Current.user.people.exists?(id: person.id)
    pdf = ProfileResumePdf.new(person, address: helpers.profile_address_words(person))
    unless pdf.anything? && (own || (person.public_profile_enabled && person.resumes_visible?))
      return not_found
    end

    send_data pdf.render, filename: ProfileResumePdf.filename(person), type: "application/pdf", disposition: "inline"
  end

  def production_show
    @show = @production.shows.find_by(id: params[:show_id])

    # Show not found or not publicly visible
    return not_found unless @show && @show.public_profile_visible? && !@show.canceled

    # HTTP caching for show page
    fresh_when etag: @show.public_show_etag,
               last_modified: @show.updated_at,
               public: true
    return if request.fresh?(response)

    render "public_profiles/production_show"
  end

  private

  def find_entity
    key = params[:public_key]

    # People and productions share these addresses. Whoever holds the
    # address now comes first, of either kind; an address somebody used to
    # have is only looked at when nobody holds it now, so an old address
    # never takes a page away from its current holder. Addresses are shared
    # by people and productions (PublicKeyService).
    @person = Person.find_by(public_key: key)
    @production = Production.find_by(public_key: key) unless @person

    unless @person || @production
      moved = PublicKeyService::KINDS.lazy.filter_map { |kind| holder_of_old_address(kind, key) }.first
      if moved
        redirect_to public_profile_path(moved.public_key), status: :moved_permanently
        return
      end
    end

    # If none found, 404
    return not_found(:profile) unless @person || @production

    # Set @entity for the views (a person; a production's views use @production directly)
    @entity = @person
  end

  def find_production
    key = params[:public_key]

    @production = Production.find_by(public_key: key)

    # If not found, check if it's an old key that was changed
    unless @production
      moved = holder_of_old_address(Production, key)
      if moved
        redirect_to public_profile_show_path(moved.public_key, params[:show_id]), status: :moved_permanently
        return
      end
    end

    # Production not found or not enabled
    not_found unless @production && @production.public_profile_enabled
  end

  # There is nothing to see at this address: no public profile (:profile),
  # or no page of any other kind.
  def not_found(kind = :page)
    @missing = kind
    render "public_profiles/not_found", status: :not_found
  end

  # The record of this kind that used to have this address, if any.
  def holder_of_old_address(kind, key)
    kind.where.not(old_keys: nil).find_each do |record|
      old_keys = begin
        JSON.parse(record.old_keys)
      rescue StandardError
        []
      end
      return record if old_keys.include?(key)
    end
    nil
  end

  def resume_session_if_present
    resume_session
  end
end
