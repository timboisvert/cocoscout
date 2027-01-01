# frozen_string_literal: true

module PublicApi
  module V1
    # Patrons (1.7): one record per person who purchased or gave, matched by
    # email within the organization. For organizations on Pro that use
    # Ticketing; others get an empty list.
    class PatronsController < BaseController
      def index
        scope = patrons.includes(:emails)
        scope = scope.where(id: PatronEmail.where(organization_id: current_organization.id, email: params[:email].to_s.strip.downcase).select(:patron_id)) if params[:email].present?
        scope = scope.matching(params[:q]) if params[:q].present?
        scope = scope.where("patrons.updated_at > ?", time_param(:updated_since)) if params[:updated_since].present?
        paginate(scope) { |patron| Api::Presenters.patron(patron) }
      end

      def show
        render_one Api::Presenters.patron(patrons.includes(:emails).find(params[:id]))
      end

      private

      def patrons
        Patrons.for?(current_organization) ? Patron.where(organization_id: current_organization.id) : Patron.none
      end
    end
  end
end
