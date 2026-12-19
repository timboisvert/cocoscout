# frozen_string_literal: true

module Manage
  # Addresses of a production's auditions from before 1.5.3, still in emails
  # and bookmarks (/manage/signups/auditions/:production_id/...): they open
  # the production's audition now, or the Sign-ups list when it has none.
  class AuditionOldAddressesController < Manage::ManageController
    def show
      production = Current.organization&.productions&.find_by(id: params[:production_id])
      audition = production && (production.active_audition_cycle || production.audition_cycles.order(created_at: :desc).first)
      return redirect_to(manage_signups_path) unless audition

      person = params[:rest].to_s[%r{requests/(\d+)}, 1].then { |id| id && audition.audition_requests.find_by(id: id)&.requestable_id }
      redirect_to manage_audition_path(audition, person: person)
    end
  end
end
