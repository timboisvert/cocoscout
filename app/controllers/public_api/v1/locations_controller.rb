# frozen_string_literal: true

module PublicApi
  module V1
    class LocationsController < BaseController
      def index
        paginate(current_organization.locations.includes(:location_spaces)) { |l| Api::Presenters.location(l) }
      end

      def show
        render_one Api::Presenters.location(current_organization.locations.find(params[:id]))
      end

      # POST /v1/locations { name, address1, address2, city, state, postal_code, rooms: [{ name, capacity }] }
      # Every location has a room: without rooms, it gets one named Main room.
      def create
        location = nil
        Location.transaction do
          location = current_organization.locations.create!(Api::Params.location_attributes(body))
          save_rooms(location, fresh: true)
        end
        render_one Api::Presenters.location(location.reload), status: :created
      end

      # PATCH /v1/locations/:id { name, address…, archived, rooms: [{ id, name, capacity }] }
      # A room with an id is changed; one without is added. Rooms are never
      # removed here: shows and their seats may be in them.
      def update
        location = current_organization.locations.find(params[:id])
        Location.transaction do
          attrs = Api::Params.location_attributes(body)
          attrs[:archived_at] = Api::Params.bool(body[:archived], default: false) ? (location.archived_at || Time.current) : nil if body.key?(:archived)
          location.update!(attrs)
          save_rooms(location, fresh: false)
        end
        render_one Api::Presenters.location(location.reload)
      end

      private

      def save_rooms(location, fresh:)
        return unless body.key?(:rooms)
        raise Error.new("bad_parameter", "rooms is a list like [{ \"name\": \"Main room\", \"capacity\": 68 }].", status: :bad_request) unless body[:rooms].is_a?(Array)

        # A new location's first room is the one every location is given.
        spare = fresh ? location.location_spaces.order(:id).first : nil
        body[:rooms].each do |row|
          row = row.respond_to?(:to_unsafe_h) ? row.to_unsafe_h.stringify_keys : row.to_h.stringify_keys
          attrs = {}
          attrs[:name] = row["name"].to_s.squish if row.key?("name")
          attrs[:capacity] = row["capacity"].presence&.to_i if row.key?("capacity")
          if row["id"].present? then location.location_spaces.find(row["id"]).update!(attrs)
          elsif spare
            spare.update!(attrs)
            spare = nil
          else location.location_spaces.create!(attrs)
          end
        end
      end
    end
  end
end
