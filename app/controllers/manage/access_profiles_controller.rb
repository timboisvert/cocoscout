# frozen_string_literal: true

module Manage
  # Accessibility for a location, and for a room (accessibility plan §1):
  # Yes / No / Ask us and a note per feature, who to ask, and the room-only
  # facts. A room answers "same as the location" unless marked different
  # here. Free on every plan: rooms never depend on Ticketing.
  class AccessProfilesController < ManageController
    before_action :ensure_user_is_global_manager, only: :update
    before_action :set_owner

    # The guide's own heading and words, on a location or a room.
    GUIDE_WORDS = %i[access_guide_title access_guide_intro access_guide_closing].freeze

    def edit
      @profile = AccessProfile.for(@owner)
    end

    def update
      return update_one if params[:feature].present?
      return update_facts if params[:facts].present?

      answers = params.fetch(:answers, {}).permit(*AccessFeatures::KEYS).to_h
      notes = params.fetch(:notes, {}).permit(*AccessFeatures::KEYS).to_h
      AccessAnswer.transaction do
        AccessFeatures::KEYS.each do |key|
          answer = answers[key].to_s
          row = @owner.access_answers.find_by(feature_key: key)
          if AccessFeatures::ANSWERS.include?(answer)
            (row || @owner.access_answers.build(feature_key: key)).update!(answer: answer, note: notes[key].to_s.strip.first(200).presence, updated_by: Current.user)
          else
            # "Same as the location" on a room, or cleared on a location.
            row&.destroy!
          end
        end
        if @space
          @space.update!(params.fetch(:location_space, {}).permit(:wheelchair_spaces, :wheelchair_spaces_note, :stage_access, :floor_label, *GUIDE_WORDS))
        else
          @location.update!(params.fetch(:location, {}).permit(:access_email, :access_phone, *GUIDE_WORDS))
        end
      end
      redirect_to (@space ? manage_location_space_path(@location, @space) : manage_location_path(@location)), notice: "Accessibility saved."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to (@space ? manage_location_space_access_path(@location, @space) : manage_location_access_path(@location)), alert: e.record.errors.full_messages.to_sentence
    end

    private

    # One answer, saved as it is tapped: Yes, No, or Ask us with its note;
    # "clear" takes the answer away (a room goes back to its location's);
    # "open" is a room's line switched to "Different here" with nothing
    # chosen yet, which saves nothing. Only what changed is redrawn.
    def update_one
      # The fixed list of features in code, not a record.
      @feature = AccessFeatures::BY_KEY[params[:feature].to_s]
      return head(:unprocessable_content) unless @feature

      @group = AccessFeatures::GROUPS.find { |group| group[:features].include?(@feature) }
      row = @owner.access_answers.find_by(feature_key: @feature.key)
      was = row&.answer
      answer = params[:answer].to_s
      note = params[:note].to_s.strip.first(200).presence
      @open = false
      case params[:mode].to_s
      when "clear" then row&.destroy!
      when "open" then @open = row.nil?
      else
        if AccessFeatures::ANSWERS.include?(answer)
          (row || @owner.access_answers.build(feature_key: @feature.key)).update!(answer: answer, note: note, updated_by: Current.user)
        elsif row
          row.update!(note: note, updated_by: Current.user)
        end
      end
      @owner.access_answers.reset
      @row_changed = params[:mode].present? || was != @owner.access_answers.find_by(feature_key: @feature.key)&.answer
      @profile = AccessProfile.for(@owner)
      respond_to do |format|
        format.turbo_stream
        format.html { redirect_to access_path }
      end
    end

    # Who to ask (a location) or the room's own facts, from the page's one
    # small form: back to the same page, where the guide shows them.
    def update_facts
      if @space
        @space.update!(params.fetch(:location_space, {}).permit(:wheelchair_spaces, :wheelchair_spaces_note, :stage_access, :floor_label, *GUIDE_WORDS))
      else
        @location.update!(params.fetch(:location, {}).permit(:access_email, :access_phone, *GUIDE_WORDS))
      end
      redirect_to access_path, notice: "Saved."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to access_path, alert: e.record.errors.full_messages.to_sentence
    end

    def access_path = @space ? manage_location_space_access_path(@location, @space) : manage_location_access_path(@location)

    def set_owner
      @location = Current.organization.locations.find(params[:location_id])
      @space = params[:space_id].present? ? @location.location_spaces.find(params[:space_id]) : nil
      @owner = @space || @location
    end
  end
end
