# frozen_string_literal: true

module Manage
  # An audition's Settings (1.5.3), on the settings frame: its name, dates,
  # and link; how people audition; who reviews; and deleting it.
  class AuditionSettingsController < Manage::ManageController
    include AuditionPage

    SECTIONS = AuditionPagesHelper::SETTINGS.keys.freeze

    before_action :ensure_can_change_audition
    before_action :set_section

    def show; end

    def update
      case @section
      when "dates" then save_dates
      when "how" then save_how
      when "reviewing" then save_reviewing
      when "emails" then done(@audition.update(params.require(:audition).permit(:notify_on_submission)))
      else redirect_to(manage_audition_settings_path(@audition))
      end
    end

    private

    def set_section
      @section = SECTIONS.include?(params[:section]) ? params[:section] : "dates"
    end

    def save_dates
      fields = params.require(:audition).permit(:name, :opens_at, :closes_at, :listed_in_directory)
      fields[:name] = fields[:name].to_s.squish.presence if fields.key?(:name)
      done(@audition.update(fields))
    end

    # How people audition can change until the first audition request; after
    # it, only between "Their request is enough" and "In person, in
    # sessions", which ask the same of them.
    def save_how
      fields = params.require(:audition).permit(:auditions_by, :video_with_request, :allow_slot_changes)
      wanted = fields[:auditions_by]
      if wanted && wanted != @audition.auditions_by && !AuditionSettingsController.how_can_change?(@audition, wanted)
        return redirect_to(manage_audition_settings_path(@audition, "how"), alert: "People have already sent audition requests, so this can only change between Their request and In person.", status: :see_other)
      end

      done(@audition.update(fields))
    end

    def save_reviewing
      fields = params.require(:audition).permit(:reviewer_access_type, :voting_enabled)
      saved = AuditionCycle.transaction do
        @audition.update!(fields)
        if @audition.reviewer_access_type == "specific"
          ids = Array(params[:reviewer_person_ids]).compact_blank.map(&:to_i)
          ids = Current.organization.people.where(id: ids).pluck(:id)
          @audition.audition_reviewers.where.not(person_id: ids).destroy_all
          (ids - @audition.audition_reviewers.pluck(:person_id)).each { |id| @audition.audition_reviewers.create!(person_id: id) }
        else
          @audition.audition_reviewers.destroy_all
        end
        true
      rescue ActiveRecord::RecordInvalid
        false
      end
      done(saved)
    end

    def done(saved)
      if saved
        redirect_to manage_audition_settings_path(@audition, @section), notice: "Saved.", status: :see_other
      else
        redirect_to manage_audition_settings_path(@audition, @section), alert: @audition.errors.full_messages.to_sentence.presence || "That could not be saved.", status: :see_other
      end
    end

    public

    def self.how_can_change?(audition, wanted)
      return true unless audition.audition_requests.exists?

      [ audition.auditions_by, wanted ].sort == %w[in_person request]
    end
  end
end
