# frozen_string_literal: true

module PublicApi
  module V1
    class MailingListsController < BaseController
      def index
        paginate(current_organization.mailing_lists) { |l| Api::Presenters.mailing_list(l) }
      end

      def show
        render_one Api::Presenters.mailing_list(current_organization.mailing_lists.find(params[:id]))
      end
    end
  end
end
