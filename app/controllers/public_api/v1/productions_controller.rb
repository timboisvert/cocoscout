# frozen_string_literal: true

module PublicApi
  module V1
    class ProductionsController < BaseController
      def index
        scope = current_organization.productions.with_rich_text_description
        scope = params[:archived].to_s == "true" ? scope.where.not(archived_at: nil) : scope.where(archived_at: nil) unless params[:archived].to_s == "all"
        ranges = nil
        paginate(scope) do |production|
          ranges ||= show_ranges(scope)
          Api::Presenters.production(production, shows_range: ranges[production.id])
        end
      end

      def show
        production = current_organization.productions.find(params[:id])
        render_one Api::Presenters.production(production, shows_range: show_ranges(current_organization.productions.where(id: production.id))[production.id])
      end

      # POST /v1/productions { name, description }
      def create
        production = current_organization.productions.create!(name: body.require(:name).to_s.squish, description: body[:description].presence)
        render_one Api::Presenters.production(production), status: :created
      end

      # PATCH /v1/productions/:id { name, description }
      def update
        production = current_organization.productions.find(params[:id])
        attrs = {}
        attrs[:name] = body[:name].to_s.squish if body.key?(:name)
        attrs[:description] = body[:description] if body.key?(:description)
        production.update!(attrs)
        render_one Api::Presenters.production(production)
      end

      private

      def show_ranges(scope)
        Show.where(production_id: scope.select(:id), canceled: false).group(:production_id)
            .pluck(:production_id, Arel.sql("MIN(date_and_time)"), Arel.sql("MAX(date_and_time)"))
            .to_h { |id, first, last| [ id, [ first&.in_time_zone, last&.in_time_zone ] ] }
      end
    end
  end
end
