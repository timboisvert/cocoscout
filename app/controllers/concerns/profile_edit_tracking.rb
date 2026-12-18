# frozen_string_literal: true

# Records that a person changed their profile today, and which part
# (ProfileEditDay), for superadmin's Profiles page. Only a save that went
# through, never while a superadmin is impersonating, and never a lookup
# (a video's details, whether an address is free). A failure here never
# fails the save.
module ProfileEditTracking
  extend ActiveSupport::Concern

  # The part of the profile each action changes; `update` says by what it sent.
  SECTION_BY_ACTION = {
    "update_visibility" => "visibility", "update_url" => "address", "add_show_credits" => "credits",
    "set_primary_headshot" => "headshots", "frame_headshot" => "headshots",
    "update_date_visibility" => "shows", "add_show" => "shows", "change_show" => "shows", "remove_show" => "shows",
    "update_added_show_visibility" => "shows"
  }.freeze

  SECTION_BY_FIELD = {
    "profile_headshots_attributes" => "headshots", "profile_resumes_attributes" => "resumes",
    "profile_videos_attributes" => "videos", "profile_skills_attributes" => "skills",
    "performance_credits_attributes" => "credits", "performance_sections_attributes" => "credits",
    "training_credits_attributes" => "training", "socials_attributes" => "links",
    "public_profile_enabled" => "switch"
  }.freeze

  included do
    after_action :note_profile_edit, if: :profile_edit?
  end

  private

  def profile_edit?
    return false if request.get? || request.head? || impersonating?
    return false unless @person&.persisted? && response.status < 400

    action_name == "update" || SECTION_BY_ACTION.key?(action_name)
  end

  def note_profile_edit
    sent = params[:person].respond_to?(:keys) ? params[:person].keys : []
    section = SECTION_BY_ACTION[action_name] || SECTION_BY_FIELD.values_at(*sent).compact.first || "about"
    ProfileEditDay.record!(@person, section)
  rescue StandardError => e
    Rails.logger.warn("ProfileEditTracking: #{e.class}: #{e.message}")
  end
end
