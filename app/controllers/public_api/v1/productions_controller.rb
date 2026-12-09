# frozen_string_literal: true

module PublicApi
  module V1
    class ProductionsController < BaseController
      def index
        scope = current_organization.productions.with_rich_text_description.includes(:production_ticketing)
        scope = params[:archived].to_s == "true" ? scope.where.not(archived_at: nil) : scope.where(archived_at: nil) unless params[:archived].to_s == "all"
        ranges = nil
        view = embed_view
        paginate(scope) do |production|
          ranges ||= show_ranges(scope)
          Api::Presenters.production(production, shows_range: ranges[production.id], profile: profile, embed_view: view)
        end
      end

      def show
        production = current_organization.productions.find(params[:id])
        render_one Api::Presenters.production(production, shows_range: show_ranges(current_organization.productions.where(id: production.id))[production.id],
                                                          profile: profile, embed_view: embed_view)
      end

      # POST /v1/productions { name, tagline, description }
      def create
        production = current_organization.productions.create!(name: body.require(:name).to_s.squish, tagline: body[:tagline],
                                                              description: body[:description].presence)
        render_one Api::Presenters.production(production), status: :created
      end

      # PATCH /v1/productions/:id { name, tagline, description }
      def update
        production = current_organization.productions.find(params[:id])
        attrs = {}
        attrs[:name] = body[:name].to_s.squish if body.key?(:name)
        attrs[:tagline] = body[:tagline] if body.key?(:tagline)
        attrs[:description] = body[:description] if body.key?(:description)
        production.update!(attrs)
        render_one Api::Presenters.production(production)
      end

      # GET /v1/productions/:id/ticketing
      def ticketing
        render_one Api::Presenters.production_ticketing(current_organization.productions.find(params[:id]))
      end

      # PUT /v1/productions/:id/ticketing
      # { selling, fees, ticket_types: [{ name, price_cents, quantity }],
      #   opens_days_before, closes_minutes_before, max_per_order }
      # The production starts selling on CocoScout, as the Tickets question
      # in CocoScout does it: every upcoming date is listed, and the box
      # office opens if it wasn't yet. selling: false stops it.
      def update_ticketing
        production = current_organization.productions.find(params[:id])
        render_one Api::Presenters.production_ticketing(Api::TicketingSetup.production!(production, body))
      end

      private

      def profile
        @profile ||= current_organization.ticketing_profile
      end

      def show_ranges(scope)
        Show.where(production_id: scope.select(:id), canceled: false).group(:production_id)
            .pluck(:production_id, Arel.sql("MIN(date_and_time)"), Arel.sql("MAX(date_and_time)"))
            .to_h { |id, first, last| [ id, [ first&.in_time_zone, last&.in_time_zone ] ] }
      end
    end
  end
end
