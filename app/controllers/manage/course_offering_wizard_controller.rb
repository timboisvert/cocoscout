# frozen_string_literal: true

module Manage
  class CourseOfferingWizardController < ManageController
    before_action :ensure_user_is_global_manager
    before_action :load_wizard_state

    # Step 0: Is this a brand-new course, or another run of an existing one?
    def start
      @existing_courses = existing_course_productions
      # No prior courses → nothing to add a run to; skip straight to a new course.
      redirect_to(manage_course_wizard_basics_path) and return if @existing_courses.empty?
      @preselected_course_id = params[:course_id].presence
    end

    def save_start
      if params[:course_choice] == "existing" && params[:existing_course_production_id].present?
        production = Current.organization.productions.courses.find_by(id: params[:existing_course_production_id])
        if production.nil?
          @existing_courses = existing_course_productions
          flash.now[:alert] = "Pick a course to add a run to."
          render :start, status: :unprocessable_content
          return
        end
        @wizard_state[:existing_course_production_id] = production.id
        prefill_from_course(production)
      else
        @wizard_state[:existing_course_production_id] = nil
      end

      save_wizard_state
      redirect_to manage_course_wizard_basics_path
    end

    # Step 1: Course basics (title, description)
    def basics
      @step = 1
      if @wizard_state[:existing_course_production_id].present?
        @existing_course = Current.organization.productions.courses.find_by(id: @wizard_state[:existing_course_production_id])
      end
    end

    def save_basics
      @wizard_state[:title] = params[:title].presence
      @wizard_state[:subtitle] = params[:subtitle].presence
      @wizard_state[:description] = params[:description].presence

      unless @wizard_state[:title].present?
        @step = 1
        flash.now[:alert] = "Please enter a course title."
        render :basics, status: :unprocessable_content
        return
      end

      save_wizard_state
      redirect_to manage_course_wizard_instructor_path
    end

    # Step 2: Instructor info
    def instructor
      redirect_to manage_course_wizard_basics_path unless @wizard_state[:title].present?
      @step = 2
      ids = Array(@wizard_state[:instructor_person_ids]).map(&:to_i).reject(&:zero?)
      @instructor_people = ids.any? ? Person.where(id: ids).index_by(&:id).values_at(*ids).compact : []
    end

    def save_instructor
      @wizard_state[:instructor_person_ids] = Array(params[:instructor_person_ids]).map(&:to_i).reject(&:zero?)
      @wizard_state[:instructor_on_team] = params[:instructor_on_team] == "1"

      # Save instructor display options
      @wizard_state[:show_individual_photos] = params[:show_individual_photos] == "1"
      @wizard_state[:show_individual_bios] = params[:show_individual_bios] == "1"
      @wizard_state[:show_group_photo] = params[:show_group_photo] == "1"
      @wizard_state[:show_group_bio] = params[:show_group_bio] == "1"

      # Save OG image source for social sharing
      @wizard_state[:og_image_source] = params[:og_image_source].presence || "auto"

      # Save instructor preface / group bio
      @wizard_state[:instructor_preface] = params[:instructor_preface].presence

      # Handle group photo upload
      if params[:group_photo].present? && params[:group_photo].respond_to?(:original_filename)
        blob = ActiveStorage::Blob.create_and_upload!(
          io: params[:group_photo],
          filename: params[:group_photo].original_filename,
          content_type: params[:group_photo].content_type
        )
        @wizard_state[:group_photo_blob_id] = blob.id
      end

      # Save per-instructor bios
      @wizard_state[:instructor_bios] ||= {}
      if params[:instructor_bios].is_a?(ActionController::Parameters) || params[:instructor_bios].is_a?(Hash)
        params[:instructor_bios].each do |person_id, bio|
          @wizard_state[:instructor_bios][person_id.to_s] = bio.presence
        end
      end
      # Clean up bios for removed instructors
      active_ids = @wizard_state[:instructor_person_ids].map(&:to_s)
      @wizard_state[:instructor_bios].select! { |k, _| active_ids.include?(k) }

      # Handle per-instructor headshot uploads
      @wizard_state[:instructor_headshot_blob_ids] ||= {}
      if params[:instructor_headshots].is_a?(ActionController::Parameters) || params[:instructor_headshots].is_a?(Hash)
        params[:instructor_headshots].each do |person_id, file|
          next unless file.present? && file.respond_to?(:original_filename)
          blob = ActiveStorage::Blob.create_and_upload!(
            io: file,
            filename: file.original_filename,
            content_type: file.content_type
          )
          @wizard_state[:instructor_headshot_blob_ids][person_id.to_s] = blob.id
        end
      end
      @wizard_state[:instructor_headshot_blob_ids].select! { |k, _| active_ids.include?(k) }

      # Save per-instructor photo modes
      @wizard_state[:instructor_photo_modes] ||= {}
      if params[:instructor_photo_modes].is_a?(ActionController::Parameters) || params[:instructor_photo_modes].is_a?(Hash)
        params[:instructor_photo_modes].each do |person_id, mode|
          @wizard_state[:instructor_photo_modes][person_id.to_s] = mode
        end
      end
      @wizard_state[:instructor_photo_modes].select! { |k, _| active_ids.include?(k) }
      # If mode is "profile", clear any stored blob (no override needed)
      @wizard_state[:instructor_photo_modes].each do |pid, mode|
        if mode == "profile"
          @wizard_state[:instructor_headshot_blob_ids].delete(pid)
        end
      end

      # Keep instructor_name in sync with selected people
      if @wizard_state[:instructor_person_ids].any?
        people = Person.where(id: @wizard_state[:instructor_person_ids])
        @wizard_state[:instructor_name] = people.pluck(:name).join(", ")
      else
        @wizard_state[:instructor_name] = nil
      end

      save_wizard_state
      redirect_to(contract_scheduling_available? ? manage_course_wizard_schedule_source_path : manage_course_wizard_schedule_path)
    end

    # Step 3a: Where does the schedule come from? Pro orgs pick between linking
    # a contract's booked time slots and entering a fresh schedule. Producer-plan
    # orgs skip this page entirely and go straight to the schedule.
    def schedule_source
      redirect_to(manage_course_wizard_basics_path) and return unless @wizard_state[:title].present?
      redirect_to(manage_course_wizard_schedule_path) and return unless contract_scheduling_available?
      @step = 3
      @has_active_contracts = Current.organization.contracts.status_active.exists?
    end

    def save_schedule_source
      redirect_to(manage_course_wizard_schedule_path) and return unless contract_scheduling_available?

      if params[:schedule_source] == "contract" && Current.organization.contracts.status_active.exists?
        @wizard_state[:schedule_mode] = "contract"
      else
        @wizard_state[:schedule_mode] = "independent"
        @wizard_state[:contract_id] = nil
        @wizard_state[:selected_show_ids] = nil
      end

      save_wizard_state
      redirect_to manage_course_wizard_schedule_path
    end

    # Step 3: Schedule (contract time slots or manual sessions, per schedule_mode)
    def schedule
      redirect_to manage_course_wizard_basics_path unless @wizard_state[:title].present?
      @step = 3
      @contract_scheduling_available = contract_scheduling_available?
      # A stored contract mode is only honored while the plan still allows it.
      @wizard_state[:schedule_mode] = "independent" unless @contract_scheduling_available
      @contract_mode = @wizard_state[:schedule_mode] == "contract"
      @contracts = if @contract_mode
        Current.organization.contracts.status_active.order(:contractor_name)
      else
        Current.organization.contracts.none
      end
      @locations = Current.organization.locations.pickable(@wizard_state[:location_id]).order(:name)
    end

    def save_schedule
      # Contract scheduling requires the paid plan (and an org-level role);
      # everyone else schedules independently regardless of what was posted.
      contract_scheduling_allowed = contract_scheduling_available?

      @wizard_state[:contract_id] = params[:contract_id].presence&.to_i if contract_scheduling_allowed
      @wizard_state[:schedule_mode] = if contract_scheduling_allowed
        params[:schedule_mode].presence || "independent"
      else
        "independent"
      end
      @wizard_state[:location_id] = params[:location_id].presence&.to_i
      @wizard_state[:is_online] = params[:is_online] == "1"

      if @wizard_state[:schedule_mode] == "contract" && @wizard_state[:contract_id].present?
        # Store selected show IDs from the contract's events
        selected_show_ids = Array(params[:show_ids]).map(&:to_i).reject(&:zero?)
        @wizard_state[:selected_show_ids] = selected_show_ids
        @wizard_state[:sessions] = nil # Clear manual sessions
        @wizard_state[:session_rules] = nil
      else
        @wizard_state[:contract_id] = nil
        @wizard_state[:selected_show_ids] = nil

        # Parse session rules JSON if present (new format with recurring support)
        if params[:session_rules_json].present?
          begin
            rules = JSON.parse(params[:session_rules_json])
            @wizard_state[:session_rules] = rules if rules.is_a?(Array) && rules.any?
          rescue JSON::ParserError
            # Fall through to legacy format
          end
        end

        # Also store manually entered sessions (legacy single-session inputs)
        sessions = []
        if params[:session_datetimes].present?
          params[:session_datetimes].each_with_index do |dt, i|
            next if dt.blank?
            sessions << {
              datetime: dt,
              name: params[:session_names]&.[](i).presence,
              duration: params[:session_durations]&.[](i).presence&.to_i
            }
          end
        end
        @wizard_state[:sessions] = sessions
      end

      save_wizard_state
      redirect_to manage_course_wizard_pricing_path
    end

    def search_instructor
      q = params[:q].to_s.strip

      if q.blank? || q.length < 2
        render partial: "manage/course_offering_wizard/instructor_search_results",
               locals: { org_people: [], global_people: [], query: q, show_invite: false }
        return
      end

      # Search within organization people
      org_people = Current.organization.people.where(
        "LOWER(name) LIKE LOWER(:q) OR LOWER(email) LIKE LOWER(:q)",
        q: "%#{q}%"
      ).limit(10).to_a

      # Search globally (people not in this org): by name, profile key or
      # exact email, never part of an email (PersonSearch).
      org_person_ids = Current.organization.people.pluck(:id)
      global_people = PersonSearch.outside(q).where.not(id: org_person_ids).limit(10).to_a

      # Show invite if query looks like an email with no exact match
      show_invite = q.include?("@") &&
        org_people.none? { |p| p.email&.downcase == q.downcase } &&
        global_people.none? { |p| p.email&.downcase == q.downcase }

      render partial: "manage/course_offering_wizard/instructor_search_results",
             locals: { org_people: org_people, global_people: global_people, query: q, show_invite: show_invite }
    end

    # Invite a new person as instructor (creates Person + User + sends invitation)
    def invite_instructor
      email = params[:email]&.strip&.downcase
      name = params[:name]&.strip

      if email.blank? || name.blank?
        render json: { success: false, error: "Name and email are required" }, status: :unprocessable_content
        return
      end

      # Check if person with this email already exists
      existing_person = Person.find_by(email: email)

      if existing_person
        # Add to org if needed
        unless existing_person.organizations.include?(Current.organization)
          existing_person.organizations << Current.organization
        end

        @wizard_state[:instructor_person_ids] = (Array(@wizard_state[:instructor_person_ids]) + [ existing_person.id ]).uniq
        @wizard_state[:instructor_name] = Person.where(id: @wizard_state[:instructor_person_ids]).pluck(:name).join(", ")
        save_wizard_state

        render json: { success: true, person_id: existing_person.id, message: "#{existing_person.name} selected as instructor" }
      else
        # Create new person and user account
        person = Person.create!(name: name, email: email)
        person.organizations << Current.organization

        user = User.create_unclaimed!(email_address: email)
        person.update!(user: user)

        # Send invitation email
        invitation = PersonInvitation.create!(
          email: email,
          organization: Current.organization
        )
        Manage::PersonMailer.person_invitation(invitation).deliver_later

        @wizard_state[:instructor_person_ids] = (Array(@wizard_state[:instructor_person_ids]) + [ person.id ]).uniq
        @wizard_state[:instructor_name] = Person.where(id: @wizard_state[:instructor_person_ids]).pluck(:name).join(", ")
        save_wizard_state

        render json: {
          success: true,
          person_id: person.id,
          message: "Invitation sent to #{name}. They've been selected as instructor."
        }
      end
    rescue ActiveRecord::RecordInvalid => e
      render json: { success: false, error: e.message }, status: :unprocessable_content
    end

    # Step 4: Pricing
    def pricing
      redirect_to manage_course_wizard_basics_path unless @wizard_state[:title].present?
      @step = 4
      @pwyc_contract = pwyc_contract
      @course_periods = course_periods
    end

    def save_pricing
      # Pay what you can (Tim, 2026-12-19): the minimum and any amounts of
      # the run's own, saved on the course or the run once it's made.
      if params[:pricing] == "pay_what_you_can"
        choice = CoursePricingWay.read(Current.organization, params, already: pwyc_contract.present?)
        if choice.is_a?(String)
          @step = 4
          @pwyc_contract = pwyc_contract
          @course_periods = course_periods
          flash.now[:alert] = choice
          return render(:pricing, status: :unprocessable_content)
        end
        @wizard_state.merge!(pricing: "pay_what_you_can", price_cents: choice.minimum_cents, pwyc_amounts: choice.amounts, pwyc_another: choice.another, periods: nil,
                             early_bird_price_cents: nil, early_bird_days_before: nil, early_bird_deadline: nil, currency: params[:currency].presence || "usd")
        save_wizard_state
        return redirect_to(manage_course_wizard_details_path)
      end
      @wizard_state[:pricing] = "fixed"

      # $0 is a price: a course at $0 carries no fees.
      price_dollars = params[:price_dollars].to_s.strip
      if price_dollars.blank? || price_dollars.to_f.negative?
        @step = 4
        @pwyc_contract = pwyc_contract
        @course_periods = course_periods
        flash.now[:alert] = "Please enter a price. Enter 0 for a course that costs nothing."
        render :pricing, status: :unprocessable_content
        return
      end

      @wizard_state[:price_cents] = (price_dollars.to_f * 100).round
      @wizard_state[:currency] = params[:currency].presence || "usd"

      # Prices by period, for a new course (another run uses its course's).
      # Each ends a number of days before the first session (CoursePricePeriod).
      periods = read_periods
      if periods.is_a?(String)
        @step = 4
        @pwyc_contract = pwyc_contract
        @course_periods = course_periods
        @wizard_state[:periods] = @typed_periods
        flash.now[:alert] = periods
        return render(:pricing, status: :unprocessable_content)
      end
      @wizard_state[:periods] = periods
      @wizard_state.merge!(early_bird_price_cents: nil, early_bird_days_before: nil, early_bird_deadline: nil, early_bird_prefilled: nil)

      save_wizard_state
      redirect_to manage_course_wizard_details_path
    end

    # Step 5: Capacity & registration windows, page content
    def details
      redirect_to manage_course_wizard_basics_path unless @wizard_state[:title].present?
      @step = 5
      # Approval is the course's own setting (CourseApproval): chosen here
      # for a new course, and shown for another run of one that has it.
      if @wizard_state[:existing_course_production_id].present?
        @existing_course = Current.organization.productions.courses.find_by(id: @wizard_state[:existing_course_production_id])
      end
    end

    def save_details
      @wizard_state[:capacity] = params[:capacity].presence&.to_i
      @wizard_state[:registration_mode] = params[:registration_mode].presence || "auto"
      if @wizard_state[:registration_mode] == "custom"
        @wizard_state[:opens_at] = params[:opens_at].presence
        @wizard_state[:closes_at] = params[:closes_at].presence
      else
        @wizard_state[:opens_at] = nil
        @wizard_state[:closes_at] = nil
      end
      @wizard_state[:instruction_text] = params[:instruction_text].presence
      @wizard_state[:success_text] = params[:success_text].presence
      @wizard_state[:listed_in_directory] = params[:listed_in_directory] == "1"
      @wizard_state[:approval_required] = params[:approval_required] == "1" if @wizard_state[:existing_course_production_id].blank?

      save_wizard_state
      redirect_to manage_course_wizard_review_path
    end

    # Step 6: Review
    def review
      redirect_to(manage_course_wizard_basics_path) and return unless @wizard_state[:title].present?
      redirect_to(manage_course_wizard_pricing_path) and return unless @wizard_state[:price_cents].present?
      @step = 6

      # Load instructor people for display
      ids = Array(@wizard_state[:instructor_person_ids]).map(&:to_i).reject(&:zero?)
      @instructor_people = ids.any? ? Person.where(id: ids).index_by(&:id).values_at(*ids).compact : []

      # Load contract for display if linked
      if @wizard_state[:contract_id].present?
        @contract = Current.organization.contracts.find_by(id: @wizard_state[:contract_id])
        if @contract && @wizard_state[:selected_show_ids].present?
          @selected_shows = @contract.contract_shows
            .where(id: @wizard_state[:selected_show_ids])
            .order(:date_and_time)
        end
      end

      # Load location for display
      if @wizard_state[:location_id].present?
        @location = Current.organization.locations.find_by(id: @wizard_state[:location_id])
      end
    end

    # Create the production + course offering + shows
    def create_offering
      contract = nil
      # Contract-linked scheduling is Pro; a contract id cached from before a
      # plan change doesn't get to ride through here.
      if @wizard_state[:contract_id].present? && contract_scheduling_available?
        contract = Current.organization.contracts.find_by(id: @wizard_state[:contract_id])
      end

      ActiveRecord::Base.transaction do
        # Resolve the durable COURSE production this run belongs to.
        if @wizard_state[:existing_course_production_id].present?
          # "Another run" of an existing course — reuse its production. A course
          # holds many runs (offerings), so we never spawn a new production here.
          @production = Current.organization.productions.courses.find(@wizard_state[:existing_course_production_id])
        elsif contract&.production && contract.production.production_type != "course"
          # First course scheduled from a contract: convert the contract's
          # third_party booking production into the course production (avoids an
          # orphan). The contract keeps pointing at it; its rental shows stay
          # linked via space_rental.
          contract.production.update!(
            name: @wizard_state[:title],
            production_type: :course,
            casting_source: :talent_pool,
            casting_setup_completed: true
          )
          @production = contract.production
        else
          # New standalone course. NOTE: we never reassign contract.production —
          # the contract keeps its own booking production; this run just links the
          # contract for its split and tags the contract's rental shows as sessions.
          @production = Current.organization.productions.create!(
            name: @wizard_state[:title],
            production_type: :course,
            casting_source: :talent_pool,
            casting_setup_completed: true
          )
        end

        # Set up instructor people if selected
        instructor_person_ids = Array(@wizard_state[:instructor_person_ids]).map(&:to_i).reject(&:zero?)
        instructor_people = instructor_person_ids.any? ? Person.where(id: instructor_person_ids).to_a : []
        instructor_people.each do |instructor_person|
          # Ensure instructor is in the organization
          unless instructor_person.organizations.include?(Current.organization)
            instructor_person.organizations << Current.organization
          end

          # Add instructor to the production's talent pool
          talent_pool = @production.talent_pool || @production.create_talent_pool!
          unless talent_pool.people.exists?(instructor_person.id)
            talent_pool.people << instructor_person
          end
        end

        # Compute registration window
        reg_opens_at = @wizard_state[:opens_at]
        reg_closes_at = @wizard_state[:closes_at]
        if @wizard_state[:registration_mode] != "custom"
          reg_opens_at = Time.current
          # closes_at will be set after sessions are created (first session start time)
          reg_closes_at = nil
        end

        # Create the course offering
        @offering = @production.course_offerings.create!(
          title: @wizard_state[:title],
          subtitle: @wizard_state[:subtitle],
          description: @wizard_state[:description],
          instructor_name: @wizard_state[:instructor_name],
          instructor_person: instructor_people.first,
          price_cents: @wizard_state[:price_cents],
          pricing: @wizard_state[:pricing].presence || "fixed",
          currency: @wizard_state[:currency] || "usd",
          capacity: @wizard_state[:capacity],
          opens_at: reg_opens_at,
          closes_at: reg_closes_at,
          status: @wizard_state[:registration_mode] == "custom" ? :draft : :open,
          instruction_text: @wizard_state[:instruction_text],
          success_text: @wizard_state[:success_text],
          contract: contract,
          instructor_on_team: @wizard_state[:instructor_on_team] == true,
          listed_in_directory: @wizard_state[:listed_in_directory] != false,
          instructor_preface: @wizard_state[:instructor_preface],
          show_individual_photos: @wizard_state[:show_individual_photos] != false,
          show_individual_bios: @wizard_state[:show_individual_bios] != false,
          show_group_photo: @wizard_state[:show_group_photo] == true,
          show_group_bio: @wizard_state[:show_group_bio] != false,
          og_image_source: @wizard_state[:og_image_source].presence || "auto",
          created_by_user: Current.user
        )

        # Attach group photo if uploaded during wizard
        if @wizard_state[:group_photo_blob_id].present?
          group_photo_blob = ActiveStorage::Blob.find_by(id: @wizard_state[:group_photo_blob_id])
          @offering.group_photo.attach(group_photo_blob) if group_photo_blob
        end

        # Attach instructor headshot if uploaded during wizard (legacy, keep first instructor's)
        instructor_headshot_blob_ids = @wizard_state[:instructor_headshot_blob_ids] || {}
        if instructor_headshot_blob_ids.any?
          first_blob = ActiveStorage::Blob.find_by(id: instructor_headshot_blob_ids.values.first)
          @offering.instructor_headshot.attach(first_blob) if first_blob
        end

        # Create shows (sessions) for the course
        create_course_sessions!(contract)

        # The course's prices and seats, or this run's own (CourseSetup).
        # A new course's prices by period are the course's; another run
        # uses its course's as they stand.
        first_run = CourseSetup.find_by(production_id: @production.id).nil?
        CourseSetup.adopt_run!(@offering)
        if first_run && @wizard_state[:pricing] != "pay_what_you_can"
          Array(@wizard_state[:periods]).each do |period|
            period = period.to_h.symbolize_keys
            CoursePricePeriod.create!(production: @production, name: period[:name].presence, price_cents: period[:price_cents], ends_days_before: period[:days])
          end
        end
        if @wizard_state[:pricing] == "pay_what_you_can"
          # The first run makes the course Pay what you can; a later run that
          # differs from its course has its own prices.
          choice = CoursePricingWay::Choice.new(minimum_cents: @wizard_state[:price_cents].to_i, amounts: @wizard_state[:pwyc_amounts].presence,
                                                another: @wizard_state[:pwyc_another])
          setup = CourseSetup.find_by!(production_id: @production.id)
          if first_run
            CoursePricingWay.apply!(setup, choice)
            @offering.reload
          elsif @offering.own_prices? || choice.amounts
            CoursePricingWay.apply!(@offering, choice)
          end
        end

        # A new course that approves each registration (CourseApproval).
        # Only when it differs from Courses settings': otherwise the course uses theirs.
        approving = @wizard_state[:approval_required]
        if @wizard_state[:existing_course_production_id].blank? && !approving.nil? && approving != Current.organization.course_approval_required
          CourseSetup.ensure!(@production).update!(approval_required: approving)
        end

        # For auto registration mode, close registration at the first session start time
        if @wizard_state[:registration_mode] != "custom" && @offering.closes_at.nil?
          first_show = @offering.sessions.first
          @offering.update!(closes_at: first_show.date_and_time) if first_show
        end

        # Create course_offering_instructors join records with per-instructor bio/headshot
        instructor_bios = @wizard_state[:instructor_bios] || {}
        instructor_headshot_blob_ids = @wizard_state[:instructor_headshot_blob_ids] || {}
        instructor_photo_modes = @wizard_state[:instructor_photo_modes] || {}
        instructor_people.each_with_index do |instructor_person, position|
          mode = instructor_photo_modes[instructor_person.id.to_s] || "profile"
          coi = @offering.course_offering_instructors.create!(
            person: instructor_person,
            position: position,
            bio: instructor_bios[instructor_person.id.to_s],
            hide_photo: mode == "none"
          )
          if mode == "upload"
            blob_id = instructor_headshot_blob_ids[instructor_person.id.to_s]
            if blob_id.present?
              blob = ActiveStorage::Blob.find_by(id: blob_id)
              coi.headshot.attach(blob) if blob
            end
          end
        end

        # Assign instructors to the Instructor role for all sessions
        instructor_role = @production.roles.find_by(name: "Instructor")
        if instructor_role
          instructor_people.each do |instructor_person|
            @offering.sessions.each do |show|
              ShowPersonRoleAssignment.find_or_create_by!(
                show: show,
                role: instructor_role,
                assignable: instructor_person
              )
            end
          end
        end

        # The course's instructors, or this run's own (CourseInstructors).
        CourseInstructors.adopt_run!(@offering)

        # Add instructors to production team if requested
        if @offering.instructor_on_team
          instructor_people.each do |instructor_person|
            next unless instructor_person.user.present?

            ProductionPermission.find_or_create_by!(
              user: instructor_person.user,
              production: @production
            ) { |pp| pp.role = "manager" }

            ProductionNotificationSetting.find_or_create_by!(
              user: instructor_person.user,
              production: @production
            ) { |ns| ns.enabled = true }
            ProductionNotificationSetting.where(
              user: instructor_person.user,
              production: @production
            ).update_all(enabled: true)
          end
        end

        # Always add the course creator to the production team
        ProductionPermission.find_or_create_by!(
          user: Current.user,
          production: @production
        ) { |pp| pp.role = "manager" }

        ProductionNotificationSetting.find_or_create_by!(
          user: Current.user,
          production: @production
        ) { |ns| ns.enabled = true }
      end

      clear_wizard_state
      redirect_to manage_course_offering_path(@offering), notice: "Course offering created successfully!"
    rescue ActiveRecord::RecordInvalid => e
      @step = 6
      flash.now[:alert] = "Something went wrong: #{e.message}"
      ids = Array(@wizard_state[:instructor_person_ids]).map(&:to_i).reject(&:zero?)
      @instructor_people = ids.any? ? Person.where(id: ids).index_by(&:id).values_at(*ids).compact : []
      if @wizard_state[:contract_id].present?
        @contract = Current.organization.contracts.find_by(id: @wizard_state[:contract_id])
        if @contract && @wizard_state[:selected_show_ids].present?
          @selected_shows = @contract.contract_shows
            .where(id: @wizard_state[:selected_show_ids])
            .order(:date_and_time)
        end
      end
      render :review, status: :unprocessable_content
    end

    # Cancel wizard
    def cancel
      clear_wizard_state
      redirect_to manage_course_offerings_path, notice: "Course creation cancelled."
    end

    private

    # Contract-linked scheduling is a Pro (paid) capability, and contracts are
    # org-level, so it's only offered to users with an org-level role.
    # Another run of a course: the course's prices by period, which the
    # run uses. Nil for a new course, which sets its own in the wizard.
    def course_periods
      id = @wizard_state[:existing_course_production_id]
      production = id.present? && Current.organization.productions.courses.find_by(id: id)
      production ? CoursePricePeriod.of_course(production.id).to_a.sort_by { |period| -period.ends_days_before.to_i } : nil
    end

    # The Pricing step's rows read into [{ name:, price_cents:, days: }],
    # or the words of what's wrong. Rows left empty or removed are dropped.
    def read_periods
      return nil if course_periods

      rows = (params[:periods].respond_to?(:values) ? params[:periods].values : []).filter_map do |row|
        next if row[:_destroy] == "1" || (row[:name].blank? && row[:price].blank?)

        { name: row[:name].to_s.strip.first(60).presence, price: row[:price].to_s.strip, days: row[:days].to_s.strip }
      end
      @typed_periods = rows.map { |row| { name: row[:name], price_cents: (row[:price].to_f * 100).round, days: row[:days].to_i } }
      return "Enter a price for #{rows.find { |row| row[:price].blank? }[:name]}." if rows.any? { |row| row[:price].blank? }
      return "A price can't be less than 0." if rows.any? { |row| row[:price].to_f.negative? }
      return "Enter how many days before the first session each price ends, 0 or more." unless rows.all? { |row| row[:days].match?(/\A\d+\z/) }
      return "Two prices can't end on the same day." if rows.map { |row| row[:days].to_i }.uniq.size != rows.size

      @typed_periods
    end

    # The contract this run is scheduled on, when its terms price it Pay
    # what you can (Tim, 2026-12-21): the run can be priced that way whatever
    # Courses settings say, and starts out that way.
    def pwyc_contract
      return @pwyc_contract_read if defined?(@pwyc_contract_read)

      contract = @wizard_state[:contract_id].present? && contract_scheduling_available? &&
                 Current.organization.contracts.find_by(id: @wizard_state[:contract_id])
      way = contract && ContractTicketsAnswer.way_of(contract.draft_ticketing || {})
      @pwyc_contract_read = (contract if way && way[:pricing] == "pay_what_you_can") || nil
    end

    def contract_scheduling_available?
      Current.organization.on_paid_plan? &&
        Current.user.organization_roles.where(organization: Current.organization).exists?
    end

    # Course productions that already have at least one run — candidates for
    # "another run of an existing course."
    def existing_course_productions
      Current.organization.productions.courses
             .includes(:course_offerings)
             .select { |p| p.course_offerings.any? }
             .sort_by { |p| p.name.to_s.downcase }
    end

    # Prefill the wizard from a course's most recent run so re-running it is fast.
    # Deliberately skips dates/sessions — a new run has its own schedule.
    def prefill_from_course(production)
      latest = production.course_offerings.max_by(&:created_at)
      return unless latest

      @wizard_state[:title] = latest.title
      @wizard_state[:subtitle] = latest.subtitle
      @wizard_state[:description] = latest.description.to_s
      # The course's own price and seats (CourseSetup); its one period, when
      # it has just one, is offered as the early bird price.
      setup = production.course_setup
      @wizard_state[:price_cents] = setup&.price_cents || latest.price_cents
      @wizard_state[:pricing] = setup&.pricing || latest.pricing
      @wizard_state[:currency] = latest.currency
      @wizard_state[:capacity] = setup ? setup.capacity : latest.capacity
      @wizard_state[:periods] = nil
      @wizard_state[:instructor_name] = latest.instructor_name
      @wizard_state[:instructor_person_ids] = latest.course_offering_instructors.order(:position).map(&:person_id)
    end

    def create_course_sessions!(contract)
      if @wizard_state[:schedule_mode] == "contract" && contract.present? && @wizard_state[:selected_show_ids].present?
        # Move selected shows from the contract's production to the course production
        shows = contract.contract_shows.where(id: @wizard_state[:selected_show_ids])
        shows.each do |show|
          show.update!(production: @production, event_type: "class", course_offering: @offering)
        end
      else
        # Create from session rules (new format with recurring support)
        if @wizard_state[:session_rules].present?
          @wizard_state[:session_rules].each do |rule|
            rule = rule.with_indifferent_access
            if rule[:type] == "single" && rule[:datetime].present?
              dt = Time.zone.parse(rule[:datetime])
              duration = rule[:duration_minutes]&.to_i || 60
              @production.shows.create!(
                date_and_time: dt,
                duration_minutes: duration,
                event_type: "class",
                course_offering: @offering,
                location_id: @wizard_state[:location_id],
                is_online: @wizard_state[:is_online] || false
              )
            elsif rule[:type] == "recurring"
              expand_recurring_sessions(rule)
            end
          end
        end

        # Also create from manually entered dates (single sessions from form inputs)
        if @wizard_state[:sessions].present?
          @wizard_state[:sessions].each do |session|
            next if session[:datetime].blank? && session["datetime"].blank?
            dt = Time.zone.parse(session[:datetime] || session["datetime"])
            duration = (session[:duration] || session["duration"])&.to_i || 60
            @production.shows.create!(
              date_and_time: dt,
              duration_minutes: duration,
              secondary_name: session[:name] || session["name"],
              event_type: "class",
              course_offering: @offering,
              location_id: @wizard_state[:location_id],
              is_online: @wizard_state[:is_online] || false
            )
          end
        end
      end
    end

    def expand_recurring_sessions(rule)
      start_date = Date.parse(rule[:start_date])
      end_date = Date.parse(rule[:end_date])
      time_parts = (rule[:time] || "19:00").split(":")
      hour = time_parts[0].to_i
      minute = time_parts[1].to_i
      duration = rule[:duration_minutes]&.to_i || 60
      day_of_week = rule[:day_of_week]&.to_i || 1
      frequency = rule[:frequency] || "weekly"

      # Find the first occurrence on or after start_date
      current = start_date
      days_ahead = (day_of_week - current.wday) % 7
      current += days_ahead

      step = frequency == "biweekly" ? 14 : 7

      while current <= end_date
        dt = Time.zone.local(current.year, current.month, current.day, hour, minute)
        @production.shows.create!(
          date_and_time: dt,
          duration_minutes: duration,
          event_type: "class",
          course_offering: @offering,
          location_id: @wizard_state[:location_id],
          is_online: @wizard_state[:is_online] || false
        )
        current += step
      end
    end

    def load_wizard_state
      @wizard_state = Rails.cache.read(wizard_cache_key) || {}
      @wizard_state = @wizard_state.with_indifferent_access
    end

    def save_wizard_state
      Rails.cache.write(wizard_cache_key, @wizard_state.to_h, expires_in: 24.hours)
    end

    def clear_wizard_state
      Rails.cache.delete(wizard_cache_key)
    end

    def wizard_cache_key
      "course_offering_wizard:#{Current.user.id}:#{Current.organization.id}"
    end
  end
end
