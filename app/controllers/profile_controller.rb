# frozen_string_literal: true

class ProfileController < ApplicationController
  include ModeNeutralPage
  before_action :set_person
  include ProfileAddedShows
  include ProfileEditTracking
  # Each call asks a video site about one link.
  rate_limit to: 30, within: 1.minute, only: :video_details, name: "profile_video_details",
             with: -> { head :too_many_requests }
  # The profile is edited full screen (Tim, 2026-12-14): one bar across the
  # top with the way back, and its sections listed down the left like a
  # settings page's, each at its own address. Not the app's menu with a
  # second list beside it, and not a menu of its own made to look like the
  # app's.
  layout "full_screen"
  # A save that fails draws the editor again, so it needs a section too.
  before_action :set_section, only: %i[index show update]

  def index
    # If @person is nil, set_person already issued a redirect. The profile
    # opens on the performer and the list of what is left; it has no
    # welcome box (Tim, 2026-12-14: "That's not the right way to do it").
    ask_about_videos_never_asked_about
    keep_confirmed_credits_true
  end

  # "3 shows you were in are not in your credits": the ticked ones become
  # credits the organization confirms, and the ones unticked are left off
  # and not offered again. "Skip all of these" leaves them all off.
  def add_show_credits
    shows = ProfileShowCredits.new(@person)
    listed = Array(params[:listed]).map(&:to_i)
    ticked = params[:skip] ? [] : Array(params[:production_ids]).map(&:to_i) & listed
    added = shows.add!(ticked, section_choice: params[:section_choice])
    shows.leave_off!(listed - ticked)
    @person.reload

    notice = added.any? ? "#{added.size} #{'credit'.pluralize(added.size)} added" : "Skipped. #{listed.one? ? "It is" : "They are"} in Credits, under “Shows you left off”."
    # From the Overview there is no credits list on the page to redraw: go to
    # it when one was added, and stay when they were all skipped.
    return redirect_to(helpers.profile_editor_path(@person, added.any? ? "credits" : "overview"), notice: notice, status: :see_other) if params[:from] == "overview"

    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: [
          turbo_stream.replace("performance-history", partial: "shared/profiles/performance_credits", locals: { entity: @person }),
          turbo_stream.replace("profile-checklist", partial: "profile/checklist", locals: { person: @person }),
          *public_profile_streams,
          turbo_stream.update("notice-container", partial: "shared/notice", locals: { notice: notice })
        ]
      end
      format.html { redirect_to helpers.profile_editor_path(@person, "credits"), notice: notice }
    end
  end

  # Show/edit a specific profile (when selected from dropdown)
  def show
    # @person is already set by set_person with the ID from params
    ask_about_videos_never_asked_about
    keep_confirmed_credits_true
    render :index
  end

  # What a pasted link is, before it is added: the video's name, picture, and
  # length from its own site, and whether it can play in the page. Changes
  # nothing.
  def video_details
    video = ProfileVideo.new(url: params[:url].to_s.strip)
    video.valid?
    render json: VideoLinkDetails.preview(video)
  end

  def update
    permitted = person_params
    was_waiting = PublicProfile.new(Person.find(@person.id)).waiting?

    if @person.update(permitted)
      # Turning the public profile off or on, or saving a window's own form, changes the whole page
      # (the bar, the box, whose profile it says this is): draw it again.
      if params[:whole_page].present?
        notice = permitted.key?(:public_profile_enabled) ? public_profile_notice : "Profile saved"
        return redirect_to(helpers.profile_editor_path(@person), notice: notice, status: :see_other)
      end

      respond_to do |format|
        format.json do
          # For JSON requests (from modal), return the uploaded file info
          response_data = { success: true }

          if person_params[:profile_resumes_attributes].present?
            resume = @person.profile_resumes.order(created_at: :desc).first
            if resume&.file&.attached?
              response_data[:resume] = {
                id: resume.id,
                filename: resume.file.filename.to_s,
                content_type: resume.file.content_type,
                url: rails_blob_path(resume.file, only_path: true)
              }

              # Generate preview URL if possible
              if resume.file.content_type == "application/pdf" && resume.file.representable?
                response_data[:resume][:preview_url] =
                  rails_representation_url(resume.file.representation(resize_to_limit: [ 300, 400 ]))
              elsif resume.file.content_type.start_with?("image/")
                response_data[:resume][:preview_url] =
                  rails_blob_path(resume.file.variant(resize_to_fill: [ 300, 400 ]), only_path: true)
              end
            end
          end

          if person_params[:profile_headshots_attributes].present?
            headshot = @person.profile_headshots.reorder(created_at: :desc).first
            if headshot&.image&.attached?
              response_data[:headshot] = {
                id: headshot.id,
                filename: headshot.image.filename.to_s,
                preview_url: rails_blob_path(headshot.picture(resize_to_fill: [ 300, 400 ]), only_path: true)
              }
            end
          end

          render json: response_data
        end
        format.turbo_stream do
          # Reload associations to ensure newly saved items are included
          @person.reload

          # Only reload sections that were actually updated
          streams = []

          if person_params[:profile_headshots_attributes].present?
            streams << turbo_stream.replace("headshots", partial: "shared/profiles/headshots",
                                                         locals: { entity: @person })
          end

          if person_params[:profile_resumes_attributes].present?
            streams << turbo_stream.replace("resumes", partial: "shared/profiles/resumes", locals: { entity: @person })
          end

          if person_params[:profile_videos_attributes].present?
            streams << turbo_stream.replace("videos", partial: "shared/profiles/videos", locals: { entity: @person })
          end

          if person_params[:training_credits_attributes].present?
            streams << turbo_stream.replace("training", partial: "shared/profiles/training_credits",
                                                        locals: { entity: @person })
          end

          if person_params[:profile_skills_attributes].present?
            streams << turbo_stream.replace("skills", partial: "shared/profiles/skills", locals: { entity: @person })
          end

          if person_params[:performance_sections_attributes].present? || person_params[:performance_credits_attributes].present?
            streams << turbo_stream.replace("performance-history", partial: "shared/profiles/performance_credits",
                                                                   locals: { entity: @person })
          end

          if person_params[:socials_attributes].present?
            streams << turbo_stream.replace("social-media", partial: "shared/profiles/social_media",
                                                            locals: { entity: @person })
          end

          # What is left on the page changes with every save.
          streams << turbo_stream.replace("profile-checklist", partial: "profile/checklist", locals: { person: @person })
          streams.concat(public_profile_streams)

          # Always show success message using standard notice
          streams << turbo_stream.update(
            "notice-container",
            partial: "shared/notice",
            locals: { notice: was_waiting && PublicProfile.new(@person).open? ? "Profile saved. Your public profile is open now." : "Profile saved" }
          )

          render turbo_stream: streams
        end
        format.html { redirect_to helpers.profile_editor_path(@person), notice: "Profile saved" }
      end
    else
      respond_to do |format|
        format.json do
          render json: { success: false, errors: @person.errors.full_messages }, status: :unprocessable_content
        end
        format.turbo_stream do
          error_message = save_errors_in_words(@person)
          render turbo_stream: turbo_stream.update(
            "notice-container",
            partial: "shared/notice",
            locals: { notice: error_message }
          )
        end
        format.html { render :index, status: :unprocessable_content }
      end
    end
  end

  def update_visibility
    field = params[:field]
    value = params[:value] == "1"

    # Whitelist of allowed visibility fields
    allowed_fields = %w[
      bio_visible headshots_visible resumes_visible social_media_visible
      videos_visible performance_credits_visible training_credits_visible profile_skills_visible
      coming_dates_visible
    ]

    unless allowed_fields.include?(field)
      head :unprocessable_content
      return
    end

    # Update the specific visibility field
    # Switching off the one section that has something in it closes the
    # public profile, and switching it on opens it: what says so is redrawn.
    if @person.update(field => value)
      respond_to do |format|
        format.turbo_stream { render turbo_stream: public_profile_streams }
        format.any { head :ok }
      end
    else
      head :unprocessable_content
    end
  end

  # Show or hide one date they are cast in. Hiding the only thing on a
  # public profile closes it, so what says whether it's open is redrawn.
  def update_date_visibility
    if params[:value] == "1"
      @person.profile_hidden_dates.where(show_id: params[:show_id]).delete_all
    else
      date = ProfileComingDates.new(@person, whatever_their_switch: true, hidden_too: true).entries.find { |entry| entry.show.id == params[:show_id].to_i }
      return head(:not_found) unless date

      ProfileHiddenDate.insert({ person_id: @person.id, show_id: date.show.id }, unique_by: %i[person_id show_id])
    end

    respond_to do |format|
      format.turbo_stream { render turbo_stream: upcoming_shows_streams }
      format.any { head :ok }
    end
  end

  def set_primary_headshot
    # The headshot says whose profile this is: any of this account's
    # profiles. It used to be looked for on the default profile only, so
    # choosing the main headshot on a second profile was "not found".
    @person = profile_holding(ProfileHeadshot.where(profileable_type: "Person"), :profileable_id)
    headshot = @person.profile_headshots.find(params[:id])
    headshot.update(is_primary: true)

    # Reload to get fresh data
    @person.reload

    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: turbo_stream.replace(
          "headshots",
          partial: "shared/profiles/headshots",
          locals: { entity: @person }
        )
      end
      format.json { head :ok }
    end
  end

  # "Move it in its frame": which part of the headshot is shown, as the
  # performer placed it. It can be any of this account's profiles'.
  def frame_headshot
    @person = profile_holding(ProfileHeadshot.where(profileable_type: "Person"), :profileable_id)
    headshot = @person.profile_headshots.find(params[:id])
    of_width, of_height = headshot.picture_size
    placed = HeadshotFrame.by_hand(**params.require(:frame).permit(:left, :top, :width).to_h.symbolize_keys.reverse_merge(left: nil, top: nil, width: nil),
                                   of_width: of_width, of_height: of_height)
    return head :unprocessable_content unless placed && headshot.update(frame: placed.to_h)

    @person.reload
    render turbo_stream: [
      turbo_stream.replace("headshots", partial: "shared/profiles/headshots", locals: { entity: @person }),
      turbo_stream.update("notice-container", partial: "shared/notice", locals: { notice: "Headshot saved" })
    ]
  end

  def check_url_availability
    proposed_key = params[:public_key]
    result = PublicKeyService.validate(proposed_key, entity_type: :person, exclude_entity: @person)

    status = result[:available] ? :ok : :unprocessable_content
    render json: result, status: status
  end

  def update_url
    new_key = params[:person][:public_key]&.strip&.downcase

    # Check cooldown period from config
    settings = YAML.load_file(Rails.root.join("config", "profile_settings.yml"))
    cooldown_days = settings["url_change_cooldown_days"]

    if @person.public_key_changed_at && @person.public_key_changed_at > cooldown_days.days.ago
      redirect_to helpers.profile_editor_path(@person), notice: "Your address was changed too recently to change it again."
      return
    end

    if @person.update(public_key: new_key)
      redirect_to helpers.profile_editor_path(@person), notice: "Your public profile's address is changed."
    else
      redirect_to helpers.profile_editor_path(@person), notice: @person.errors.full_messages.join(", ")
    end
  end

  def change_email
    # Show form to change email
  end

  def update_email
    new_email = params[:person][:email]&.strip&.downcase

    if @person.update(email: new_email)
      redirect_to helpers.profile_editor_path(@person, "about"), notice: "Your email address is changed."
    else
      redirect_to helpers.profile_editor_path(@person, "about"), notice: @person.errors.full_messages.join(", ")
    end
  end

  private

  # What My Profile says about the public profile, wherever it says it: the
  # box on the Overview, and the way out to it in the bar. A save can open it or close it (PublicProfile).
  def public_profile_streams
    [
      turbo_stream.replace("public-profile-box", partial: "profile/public_profile", locals: { person: @person }),
      turbo_stream.replace("profile-bar-link", partial: "profile/bar_link", locals: { person: @person })
    ]
  end

  # After enabling or disabling it.
  def public_profile_notice
    return "Your public profile is disabled." unless @person.public_profile_enabled
    return "Your public profile is enabled. It opens when there is more on it than your name." if PublicProfile.new(@person).waiting?

    "Your public profile is enabled."
  end

  # What stopped a save, in the editor's own words for each field ("The year
  # must be less than or equal to 2031"), not the names the records go by.
  SAVE_ERROR_FIELDS = {
    "title" => "The show or production", "role" => "The role", "location" => "The company or venue",
    "year_start" => "The year", "year_end" => "The year it ended", "notes" => "The note", "link_url" => "The link",
    "institution" => "The school, studio, or teacher", "program" => "The program or class", "name" => "The name",
    "skill_name" => "That skill"
  }.freeze

  def save_errors_in_words(person)
    # One sentence per field: an empty name is "can't be blank", not that and "too short" as well.
    person.errors.uniq(&:attribute).map do |error|
      field = error.attribute.to_s.split(".").last
      next error.message if field == "base"

      "#{SAVE_ERROR_FIELDS[field] || field.humanize} #{error.message}"
    end.uniq.join(". ")
  end

  # Videos added before a video's site was asked about it get asked, once
  # their owner opens the editor.
  def ask_about_videos_never_asked_about
    return unless @person

    @person.profile_videos.select { |video| video.details_checked_at.nil? && VideoLinkDetails.asks?(video) }
           .each { |video| ProfileVideoDetailsJob.perform_later(video) }
  end

  def set_section
    @section = ProfileEditorHelper::SECTION_KEYS.include?(params[:section]) ? params[:section] : "overview"
  end

  # A credit the organization confirms says what the organization says now:
  # checked when its owner opens the editor.
  def keep_confirmed_credits_true
    return unless @person

    ProfileShowCredits.new(@person).sync! if @person.performance_credits.any?(&:confirmed?)
  end

  def set_person
    # For these actions params[:id] identifies a headshot, not a Person,
    # so fall through to the primary profile.
    other_id_actions = %w[set_primary_headshot frame_headshot]
    skip_id_lookup = other_id_actions.include?(action_name)

    if params[:id].present? && !skip_id_lookup
      # Load specific profile by ID, but only if user owns it
      @person = Current.user.people.includes(profile_headshots: { image_attachment: :blob }).find_by(id: params[:id])
      unless @person
        redirect_to profile_path, alert: "Profile not found"
        nil
      end
    else
      @person = Current.user.people.includes(profile_headshots: { image_attachment: :blob }).find_by(id: Current.user.primary_person&.id)
      unless @person
        # User doesn't have a profile yet - redirect to create one or show appropriate error
        redirect_to root_path, alert: "No profile found. Please contact support."
        nil
      end
    end
  end

  # The profile of this account that holds the record params[:id] names.
  # Raises RecordNotFound (a 404) for a record on anybody else's profile.
  def profile_holding(records, profile_column)
    record = records.where(profile_column => Current.user.people.select(:id)).find(params[:id])
    Current.user.people.includes(profile_headshots: { image_attachment: :blob }).find(record[profile_column])
  end

  def person_params
    permitted_params = params.require(:person).permit(
      :name, :email, :phone, :pronouns, :headline, :city, :union_status, :representation, :coming_dates_visible, :resume, :headshot, :contact_button, :bio, :public_profile_enabled,
      profile_visibility_settings: {},
      socials_attributes: %i[id platform handle name _destroy],
      profile_headshots_attributes: %i[id category is_primary position image _destroy],
      profile_resumes_attributes: %i[id name position is_primary file _destroy],
      profile_videos_attributes: %i[id title url position _destroy],
      performance_sections_attributes: [
        :id, :name, :position, :_destroy,
        { performance_credits_attributes: %i[
          id section_name title location role
          year_start year_end ongoing notes link_url position _destroy
          section_choice new_section_name
        ] }
      ],
      # A credit with no section, and every credit the editor's Add adds.
      performance_credits_attributes: %i[
        id title location role
        year_start year_end ongoing notes link_url position _destroy
        section_choice new_section_name
      ],
      training_credits_attributes: %i[
        id institution program
        year_start year_end ongoing notes position _destroy
      ]
    ).to_h

    # Manually permit the nested profile_skills_attributes hash with specific keys
    if params[:person][:profile_skills_attributes].present?
      permitted_skills = {}
      params[:person][:profile_skills_attributes].each do |key, attrs|
        permitted_skills[key] = attrs.permit(:id, :category, :skill_name, :position, :_destroy).to_h
      end
      permitted_params[:profile_skills_attributes] = permitted_skills
    end

    # Filter out profile_skills with blank skill_name (unchecked skills)
    # BUT keep skills with an ID (existing skills being updated/deleted)
    if permitted_params[:profile_skills_attributes].present?
      permitted_params[:profile_skills_attributes] = permitted_params[:profile_skills_attributes].select do |_key, attrs|
        # Keep if it has an ID (existing skill)
        has_id = attrs[:id].present? || attrs["id"].present?
        # OR if it has a skill_name (new skill being added)
        has_skill_name = (attrs[:skill_name] || attrs["skill_name"]).present?

        has_id || has_skill_name
      end
    end

    permitted_params
  end
end
