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
    end
  end
end
