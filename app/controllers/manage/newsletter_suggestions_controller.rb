# frozen_string_literal: true

module Manage
  # "Not now" on a row of Worth an email (NewsletterSuggestions), on the
  # Newsletters home: the row doesn't come back.
  class NewsletterSuggestionsController < ManageController
    def dismiss
      NewsletterSuggestions.dismiss!(Current.organization, params[:key])
      redirect_to manage_mailing_lists_path, status: :see_other
    end
  end
end
