# frozen_string_literal: true

# What the venue finder (shared/venue_finder) asks as someone adds a place:
# which venues a name finds, and whether an address is right and already
# here. For anyone signed in: an organization adding a location, and a
# performer adding a show. Nothing is saved here.
class VenuesController < ApplicationController
  include OrganizationContext

  # Which of the venues the organization already has.
  before_action :set_current_organization
  rate_limit to: 240, within: 1.minute, by: -> { Current.user&.id || request.remote_ip }

  def search
    venues = VenueSearch.new(params[:q], near: near).results
    mine = added_here(venues)
    render json: { venues: venues.map { |venue| present(venue).merge(location_id: mine[venue.id]) } }
  end

  # { errors: } when something is missing; else the address in its standard
  # form when that isn't what was typed, and the venues already there.
  def check
    place = Venue.new(place_params)
    errors = { name: "Enter the name.", address1: "Enter the street address.", city: "Enter the city.", state: "Choose the state.", postal_code: "Enter the ZIP code." }
             .select { |field, _| place[field].blank? }
    return render(json: { errors: errors }, status: :unprocessable_content) if errors.any?
    # A home is looked up nowhere and compared with nothing.
    return render(json: { entered: line(place), venues: [] }) if ActiveModel::Type::Boolean.new.cast(params.dig(:place, :private_home))

    standard = AddressLookup.standard(**place.slice(:address1, :city, :state, :postal_code).symbolize_keys)
    better = Venue.new(place.place_fields.merge(standard)) if standard
    here = [ place, better ].compact.flat_map do |one|
      Venue.at_address(VenueWords.street_key(one.address1), city: one.city, state: one.state, postal_code: one.postal_code).to_a
    end.uniq
    mine = added_here(here)
    render json: {
      entered: line(place),
      # Only a difference someone would see is a question.
      corrected: (better.slice(:address1, :city, :state, :postal_code).merge(line: line(better)) if better && line(better) != line(place)),
      street: (better || place).address1,
      venues: here.sort_by { |venue| VenueWords.similar_names?(venue.name, place.name) ? 0 : 1 }.first(5).map { |venue| present(venue).merge(location_id: mine[venue.id]) }
    }
  end

  private

  def place_params = params.expect(place: Venue::PLACE_FIELDS.map(&:to_sym))

  def organization = (Current.organization if params[:for] == "organization")

  def near = organization && (organization.locations.active.find_by(default: true) || organization.locations.active.order(:created_at).first)

  # The asking organization's own locations at these venues.
  def added_here(venues)
    return {} unless organization

    organization.locations.active.where(venue_id: venues.map(&:id)).order(id: :desc).pluck(:venue_id, :id).to_h
  end

  def line(place) = [ place.address1, place.city, [ place.state, place.postal_code ].join(" ") ].join(", ")

  def present(venue)
    { id: venue.id, name: venue.name, address: venue.address_line, short_address: venue.short_address, rooms: venue.room_names }
  end
end
