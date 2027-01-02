# frozen_string_literal: true

require "csv"

module Manage
  class CourseOfferingsController < Manage::ManageController
    before_action :load_course_offering, only: %i[
      show edit update destroy open_registration close_registration
      mark_completed reopen archive unarchive cancel_course retry_cancellation
      search_instructor update_instructor invite_instructor
      cancel_registration refund_registration add_sessions
      enable_questionnaire disable_questionnaire send_questionnaire
      questionnaire update_questionnaire_settings
      change_review tell_change mark_change_told
      new_student create_student resend_confirmation
      roster attendance save_attendance offer_box
      approvals waitlist sessions move_registration
    ]
    # Production team viewers look; managers change things (Tim, 2026-10-17).
    before_action :ensure_user_is_manager, except: %i[index show approvals waitlist sessions roster attendance questionnaire]

    def index
      all_offerings = Current.user.accessible_productions
        .courses
        .includes(:organization, course_offerings: [ :course_registrations, :course_offering_payouts, :offering_shows ])
        .flat_map(&:course_offerings)
        .sort_by(&:created_at)
        .reverse
      # Courses another organization runs with this one under a contract
      # (CoursesWithYou; Tim, 2026-12-06): the page itself until there is a
      # course of its own, a section at the top of this one after.
      @courses_with_you = CoursesWithYou.contracts_for(Current.user, Current.organization).includes(:organization, :production).order(created_at: :desc).to_a
      return redirect_to(manage_courses_with_you_path) if all_offerings.empty? && @courses_with_you.any?

      # Archived runs are hidden from the main list (collapsed section at the bottom).
      @archived_offerings = all_offerings.select(&:archived?)
      @course_offerings = all_offerings - @archived_offerings
      # One card per course, its runs underneath, newest first: a course is
      # the production, and each teaching of it is a run (CourseOffering).
      @courses = @course_offerings.group_by(&:production).sort_by { |_course, runs| runs.map(&:created_at).max }.reverse

      # Payouts overview: active courses, and which ones still owe money that
      # hasn't been sent to a payout run yet.
      @active_courses_count = @course_offerings.count { |o| o.status.in?(%w[open closed]) }
      @awaiting_payout = @course_offerings.select { |o| course_awaiting_payout?(o) }

      # Held money (course sales, collected contract payments) still to send on
      # the org's open payout run — surfaced so it's one click from the hub.
      run = PayoutBatch.current_open_draft(Current.organization)
      @course_run_pending_cents = run ? run.held_cents : 0
    end

    def show
      # A student is someone who registered and paid (Tim, 2026-12-21: "Someone
      # needs to check out and pay in order to be listed here"): never a seat
      # held while a checkout is open, one whose hold ran out, or a request
      # (those have their own section, CourseApproval). A refunded student stays.
      @registrations = @course_offering.course_registrations
        .where(status: %i[confirmed refunded])
        .includes(:person)
        .order(registered_at: :desc)
      # Students paying over time, by registration (CoursePaymentPlans).
      @pay_plans = TicketPaymentPlan.where(subject_type: "CourseRegistration", subject_id: @registrations.map(&:id), kind: CoursePaymentPlans::KIND)
                                    .includes(:payments).order(:id).index_by(&:subject_id)
      @sessions = @course_offering.sessions.to_a
      @other_runs = CourseRegistrationMove.destinations(@course_offering)

      if @course_offering.questionnaire_id?
        @questionnaire_responses_by_person = @course_offering.questionnaire
          .questionnaire_responses
          .where(respondent_type: "Person")
          .index_by(&:respondent_id)
      end
    end

    # The run's other sections (the courses refresh, 2026-12-21).
    def approvals
      @waiting = CourseApproval.waiting(@course_offering).to_a
    end

    def waitlist; end

    def sessions
      @students = students
      @sessions = @course_offering.sessions.includes(:location).to_a
    end

    def edit
      @course_setup = CourseSetup.ensure!(@production)
      @sessions = @course_offering.sessions.includes(:location)
      @instructor_people = @course_offering.instructor_people.to_a
    end

    def update
      tab = params[:tab].to_i

      attrs = course_offering_params
      saved = CourseOffering.transaction do
        next false unless @course_offering.update(attrs)

        # The course's only run that has not finished: what was saved in a
        # box with no override line is the course's (prices_and_spots_params).
        CourseSetup.ensure!(@production).update!(@course_changes) if @course_changes.present?
        if @pricing_way
          record = @pricing_way == :run ? @course_offering : CourseSetup.ensure!(@production)
          result = CoursePricingWay.save!(record, params[:course_offering])
          if result.is_a?(String)
            @course_offering.errors.add(:base, result)
            raise ActiveRecord::Rollback
          end
          @course_offering.reload
        end
        CoursePayoutTiming.changed!([ @course_offering.reload ]) if @payout_timing_changed
        true
      end
      if saved
        redirect_to manage_edit_course_offering_path(@course_offering, tab: tab), notice: "Course offering updated."
      else
        @course_setup = CourseSetup.ensure!(@production)
        @sessions = @course_offering.sessions.includes(:location)
        @instructor_people = @course_offering.instructor_people.to_a
        render :edit, status: :unprocessable_content
      end
    end

    def search_instructor
      query = params[:q].to_s.strip
      if query.length < 2
        render partial: "manage/course_offerings/instructor_search_results",
               locals: { org_people: [], global_people: [], query: query, show_invite: false }
        return
      end

      # Search within org people first
      org_people = Current.organization.people.where(
        "LOWER(name) LIKE LOWER(:q) OR LOWER(email) LIKE LOWER(:q)",
        q: "%#{query}%"
      ).limit(10).to_a

      # Search globally (exclude org people): by name, profile key or exact
      # email, never part of an email (PersonSearch).
      org_person_ids = Current.organization.people.pluck(:id)
      global_people = PersonSearch.outside(query).where.not(id: org_person_ids).limit(10).to_a

      # Show invite if query looks like an email with no exact match
      show_invite = query.include?("@") &&
        org_people.none? { |p| p.email&.downcase == query.downcase } &&
        global_people.none? { |p| p.email&.downcase == query.downcase }

      render partial: "manage/course_offerings/instructor_search_results",
             locals: { org_people: org_people, global_people: global_people, query: query, show_invite: show_invite }
    end

    def update_instructor
      # The run's own instructors, or the course's (CourseInstructors): with
      # the switch off, the people and their pay are the course's whatever
      # the form listed; the bios and photos are still this run's.
      own_instructors = params[:own_instructors] != "0"
      # The course's only run that has not finished shows no switch: the
      # people chosen here are saved for the course (CourseOffering#only_run?).
      for_course = params[:for_course] == "1" && !@course_offering.own_instructors? && @course_offering.only_run?
      person_ids = Array(params[:instructor_person_ids]).map(&:to_i).reject(&:zero?)
      person_ids = CourseInstructors.of(@course_offering.production).map(&:person_id) unless own_instructors
      instructor_on_team = params[:instructor_on_team] == "1"
      bios = params[:instructor_bios] || {}
      headshots = params[:instructor_headshots] || {}
      photo_modes = params[:instructor_photo_modes] || {}
      payout_types = params[:instructor_payout_types] || {}
      payout_values = params[:instructor_payout_values] || {}

      updates = {}
      if person_ids.any?
        people = Person.where(id: person_ids)
        updates[:instructor_person_id] = person_ids.first
        updates[:instructor_name] = people.pluck(:name).join(", ")
      else
        updates[:instructor_person_id] = nil
        updates[:instructor_name] = nil
      end
      updates[:instructor_on_team] = instructor_on_team
      updates[:own_instructors] = own_instructors && !for_course
      updates[:instructor_preface] = params[:instructor_preface].presence
      updates[:show_individual_photos] = params[:show_individual_photos] == "1"
      updates[:show_individual_bios] = params[:show_individual_bios] == "1"
      if person_ids.size <= 1
        updates[:show_group_photo] = false
        updates[:show_group_bio] = false
        updates[:og_image_source] = "auto"
      else
        updates[:show_group_photo] = params[:show_group_photo] == "1"
        updates[:show_group_bio] = params[:show_group_bio] == "1"
        updates[:og_image_source] = params[:og_image_source].presence || "auto"
      end

      if @course_offering.update(updates)
        # Attach group photo if uploaded
        if params[:group_photo].present?
          @course_offering.group_photo.attach(params[:group_photo])
        end

        # Sync course_offering_instructors join records with per-instructor data
        existing_cois = @course_offering.course_offering_instructors.index_by(&:person_id)
        @course_offering.course_offering_instructors.where.not(person_id: person_ids).destroy_all

        person_ids.each_with_index do |pid, position|
          coi = existing_cois[pid] || @course_offering.course_offering_instructors.build(person_id: pid)
          coi.position = position
          coi.bio = bios[pid.to_s] if bios.key?(pid.to_s)

          mode = photo_modes[pid.to_s] || "profile"
          coi.hide_photo = (mode == "none")
          if mode == "upload" && headshots[pid.to_s].present?
            coi.headshot.attach(headshots[pid.to_s])
          elsif mode == "profile" && coi.headshot.attached?
            coi.headshot.purge
          end

          # Standalone (no-contract) payout split: one value interpreted per type.
          ptype = payout_types[pid.to_s].presence_in(CourseOfferingInstructor::PAYOUT_TYPES) || "none"
          value = payout_values[pid.to_s]
          coi.payout_type = ptype
          coi.payout_percentage = ptype == "percentage" ? value.presence : nil
          coi.payout_cents = ptype == "flat" ? (value.to_f * 100).round : nil

          coi.save!
        end

        # Assign all instructors to the Instructor role on all sessions
        person_ids.each do |pid|
          person = Person.find(pid)
          assign_instructor_to_sessions(@course_offering, person)
        end

        # The course's people and pay, or this run's own; then each coming
        # date's Instructor role is held by whoever teaches it.
        if for_course
          rows = @course_offering.course_offering_instructors.reload.sort_by { |row| [ row.position, row.id ] }
          CourseInstructors.set!(@production, rows.map { |row| row.slice(:person_id, :payout_type, :payout_percentage, :payout_cents).symbolize_keys })
        elsif own_instructors
          CourseInstructors.changed!(@course_offering)
        else
          CourseInstructors.copy_to_run!(@course_offering)
        end

        # Manage production team membership for all instructors
        manage_instructor_team_membership(@course_offering, person_ids)

        redirect_to manage_edit_course_offering_path(@course_offering, tab: 1),
                    notice: if for_course then "Saved."
                            elsif own_instructors then "Saved. This run has its own instructors."
                            else "Saved. This run uses the course's instructors."
                            end
      else
        redirect_to manage_edit_course_offering_path(@course_offering, tab: 1), alert: "Failed to update instructor."
      end
    end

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

        render json: { success: true, person_id: person.id, message: "Invitation sent to #{name}" }
      end
    rescue ActiveRecord::RecordInvalid => e
      render json: { success: false, error: e.message }, status: :unprocessable_content
    end

    def destroy
      if @course_offering.contract_id?
        redirect_to manage_course_offering_path(@course_offering),
          alert: "This course is linked to a contract and cannot be deleted here."
        return
      end

      # Any registration (even refunded — we keep that history) blocks a hard
      # delete. To get it off your lists, Archive it instead.
      if @course_offering.course_registrations.exists?
        redirect_to manage_course_offering_path(@course_offering),
          alert: "This course has registrations, so it can't be deleted (we keep that history). Archive it instead to hide it from your lists."
        return
      end

      production = @course_offering.production
      if @course_offering.destroy
        # Clean up the now-empty course production (no other runs, shows, or contracts).
        if production && production.course_offerings.reload.none? &&
           production.shows.reload.none? && production.contracts.none?
          production.destroy
        end
        redirect_to manage_course_offerings_path, notice: "Course deleted."
      else
        redirect_to manage_course_offering_path(@course_offering),
          alert: "Couldn't delete this course: #{@course_offering.errors.full_messages.to_sentence.presence || 'it still has linked records.'}"
      end
    end

    def add_sessions
      # Dates a contract sets are added on the contract (CourseSessionDates).
      dates = CourseSessionDates.manager(@course_offering)
      unless dates.own?
        words = dates.contract? ? "This run's dates are set by your contract with #{dates.name}. Add dates on the contract." :
                                  "This run's dates are set by #{dates.name}'s contract. Request a change from #{dates.name} in Contracts."
        return redirect_to(manage_edit_course_offering_path(@course_offering, tab: 2), alert: words)
      end

      production = @course_offering.production
      session_rules_json = params[:session_rules_json]

      if session_rules_json.blank?
        redirect_to manage_edit_course_offering_path(@course_offering, tab: 2), alert: "No sessions to add."
        return
      end

      rules = JSON.parse(session_rules_json) rescue []
      created_count = 0

      rules.each do |rule|
        type = rule["type"]
        duration = (rule["duration_minutes"] || 60).to_i

        if type == "single" && rule["datetime"].present?
          dt = DateTime.parse(rule["datetime"]) rescue nil
          next unless dt
          production.shows.create!(
            date_and_time: dt,
            duration_minutes: duration,
            event_type: "class",
            course_offering: @course_offering,
            location: @course_offering.sessions.last&.location
          )
          created_count += 1
        elsif type == "recurring"
          expand_recurring_sessions(rule).each do |session_dt|
            production.shows.create!(
              date_and_time: session_dt,
              duration_minutes: duration,
              event_type: "class",
              course_offering: @course_offering,
              location: @course_offering.sessions.last&.location
            )
            created_count += 1
          end
        end
      end

      # Assign instructors to new sessions
      @course_offering.instructor_people.each do |person|
        assign_instructor_to_sessions(@course_offering, person)
      end

      redirect_to manage_edit_course_offering_path(@course_offering, tab: 2),
                  notice: "#{created_count} session#{'s' unless created_count == 1} added."
    end

    def open_registration
      return redirect_to(manage_course_offering_path(@course_offering), alert: "Add the run's sessions before opening registration.") if @course_offering.sessions.none?

      @course_offering.update!(status: :open)
      redirect_to manage_course_offering_path(@course_offering), notice: "Registration is now open."
    end

    def close_registration
      @course_offering.update!(status: :closed)
      redirect_to manage_course_offering_path(@course_offering), notice: "Registration has been closed."
    end

    # Mark a run finished — it leaves the "Active courses" count and moves to the
    # Completed section. (Auto-applied by CourseOfferingCompletionJob once every
    # session has passed; this is the manual override.)
    # The contractor's mailing list box on this run's sign-up page: this
    # organization's switch, the run's own contract's, changed with no
    # amendment. The contractor's side is notified (ContractMailingLists).
    def offer_box
      list = MailingList.course_contract_list(@course_offering)
      back = manage_edit_course_offering_path(@course_offering, tab: 5)
      return redirect_to(back, alert: "That list isn't on this course's sign-up page.") unless list && list.id == params[:list_id].to_i

      on = params[:offered] == "1"
      ContractMailingLists.set_offered_for_course!(list, @course_offering, on)
      who = list.contractor_display_name
      redirect_to back, notice: on ? "The sign-up page offers #{helpers.possessive(who)} mailing list again. #{who} is notified." :
                                     "The sign-up page no longer offers #{helpers.possessive(who)} mailing list. Nobody was taken off the list, and #{who} is notified."
    end

    def mark_completed
      @course_offering.update!(status: :completed)
      redirect_to manage_course_offering_path(@course_offering), notice: "Course marked completed."
    end

    def reopen
      @course_offering.update!(status: :closed)
      redirect_to manage_course_offering_path(@course_offering), notice: "Course reopened."
    end

    # Hide a course from the lists without deleting it (keeps registrations/history).
    def archive
      @course_offering.update!(status: :archived)
      redirect_to manage_course_offerings_path, notice: "Course archived — it's hidden from your course lists."
    end

    def unarchive
      @course_offering.update!(status: :closed)
      redirect_to manage_course_offering_path(@course_offering), notice: "Course restored."
    end

    # The course isn't happening. Marks it cancelled now — that closes
    # registration and hides it from the directory immediately — and hands the
    # rest (refunds through Stripe, removing pending registrants, cancelling the
    # sessions, telling people) to CourseCancellationJob, off the request thread.
    def cancel_course
      if @course_offering.contract_id?
        redirect_to manage_course_offering_path(@course_offering),
                    alert: "This course is part of a contract. Cancel the contract instead — that handles the course too."
        return
      end
      if @course_offering.cancelled?
        redirect_to manage_course_offering_path(@course_offering), alert: "This course is already cancelled."
        return
      end

      to_refund = @course_offering.course_registrations.confirmed.count
      @course_offering.update!(
        status: :cancelled,
        cancelled_at: Time.current,
        cancelled_by_user: Current.user,
        cancellation_notify_registrants: params[:notify_registrants] != "0"
      )
      CourseCancellationJob.perform_later(@course_offering.id)

      notice = "Course cancelled."
      notice += " Refunds are being sent to #{helpers.pluralize(to_refund, 'registrant')}." if to_refund.positive?
      redirect_to manage_course_offering_path(@course_offering), notice: notice
    end

    # A refund that Stripe turned down the first time leaves its registration
    # confirmed on a cancelled course. This runs the cancellation again — it
    # only touches what's still outstanding.
    def retry_cancellation
      unless @course_offering.cancelled?
        redirect_to manage_course_offering_path(@course_offering), alert: "This course isn't cancelled."
        return
      end

      CourseCancellationJob.perform_later(@course_offering.id)
      redirect_to manage_course_offering_path(@course_offering), notice: "Retrying the outstanding refunds."
    end

    # A session moved after students registered: read and edit the email,
    # then send it (CourseSessionChange), or mark them told.
    def change_review
      unless CourseSessionChange.pending?(@course_offering)
        redirect_to manage_course_offering_path(@course_offering), notice: "Every student knows when and where the sessions are." and return
      end

      @draft = CourseSessionChange.draft(@course_offering)
    end

    def tell_change
      count = CourseSessionChange.registrations(@course_offering).size
      redirect_to manage_course_offering_path(@course_offering) and return if count.zero?
      if params[:subject].blank? || params[:body].blank?
        redirect_to manage_course_offering_change_path(@course_offering), alert: "Write a subject and a message first." and return
      end

      CourseSessionChange.start!(@course_offering, subject: params[:subject], body: params[:body])
      redirect_to manage_course_offering_path(@course_offering), notice: "Emailing #{helpers.pluralize(count, 'student')} about the change."
    end

    def mark_change_told
      count = CourseSessionChange.mark_told!(@course_offering)
      redirect_to manage_course_offering_path(@course_offering), notice: "Marked #{helpers.pluralize(count, 'student')} as told. No emails went out."
    end

    # A student added by hand: free, or paid another way.
    def new_student
      @paid_via = params[:paid_via].presence || "cash"
      @email_them = true
    end

    def create_student
      registration = CourseStudents.add!(offering: @course_offering, name: params[:name], email: params[:email], paid_via: params[:paid_via],
                                         by: Current.user, email_them: params[:email_them] == "1", amount: params[:amount])
      redirect_to manage_new_course_offering_student_path(@course_offering, paid_via: params[:paid_via]),
                  notice: "#{registration.person.name} is registered#{', ' + registration.paid_words.downcase if registration.paid_via != 'free'}#{' (free)' if registration.paid_via == 'free'}. Add the next one, or go back."
    rescue CourseStudents::Error => e
      @name, @email, @paid_via, @email_them = params[:name], params[:email], params[:paid_via].presence || "cash", params[:email_them] == "1"
      @amount = params[:amount]
      flash.now[:alert] = e.message
      render :new_student, status: :unprocessable_content
    end

    # The roster: a printable page, or a CSV, with a box per session.
    def roster
      @students = students
      @sessions = @course_offering.sessions.to_a
      respond_to do |format|
        format.html { render layout: false }
        format.csv do
          csv = CSV.generate do |out|
            out << [ "Name", "Email", "Registered", "Paid" ] + @sessions.map { |s| s.date_and_time.strftime("%b %-d") } + [ "Attended" ]
            @students.each do |registration|
              came = @sessions.count { |s| registration.attended_show_ids.include?(s.id) }
              out << [ registration.person.name, registration.person.email, registration.registered_at.to_date.iso8601,
                       registration.paid_words || helpers.number_to_currency(registration.total_cents / 100.0) ] +
                     @sessions.map { |s| registration.attended_show_ids.include?(s.id) ? "Y" : "" } + [ "#{came} of #{@sessions.size}" ]
            end
          end
          send_data csv, filename: "#{@course_offering.short_code.downcase}-roster.csv", type: "text/csv"
        end
      end
    end

    # Who came to which session: a grid of boxes, one Save.
    def attendance
      @students = students
      @sessions = @course_offering.sessions.to_a
      # A phone takes one session at a time (V1.1 plan §4): the one asked for,
      # else today's, else the next, else the last.
      today = Time.zone.today
      @session = @sessions.find { |s| s.id.to_s == params[:session_id].to_s } ||
                 @sessions.find { |s| s.date_and_time.to_date == today } ||
                 @sessions.find { |s| s.date_and_time.to_date > today } ||
                 @sessions.last
    end

    def save_attendance
      return save_one_session_attendance if params[:session_id].present?

      session_ids = @course_offering.sessions.pluck(:id)
      raw = params.fetch(:attended, {}).permit!.to_h
      students.each do |registration|
        next unless raw.key?(registration.id.to_s)

        came = Array(raw[registration.id.to_s]).map(&:to_i).select { |id| session_ids.include?(id) }.uniq
        registration.update_columns(attended_show_ids: came)
      end
      back = params[:from] == "sessions" ? manage_course_offering_sessions_path(@course_offering) : manage_course_offering_attendance_path(@course_offering)
      redirect_to back, notice: "Attendance saved."
    end

    # One session's checklist from a phone: who was there marks that session
    # on each student and leaves their other sessions alone (the full grid
    # replaces every student's whole list).
    def save_one_session_attendance
      session = @course_offering.sessions.find(params[:session_id])
      present = Array(params[:present]).map(&:to_i)
      students.each do |registration|
        came = registration.attended_show_ids.to_a
        came = present.include?(registration.id) ? (came | [ session.id ]) : (came - [ session.id ])
        registration.update_columns(attended_show_ids: came) unless came.sort == registration.attended_show_ids.to_a.sort
      end
      redirect_to manage_course_offering_attendance_path(@course_offering, session_id: session.id), notice: "Attendance saved."
    end

    def resend_confirmation
      registration = @course_offering.course_registrations.confirmed.find(params[:registration_id])
      CourseRegistrationMailer.confirmation(registration).deliver_later
      redirect_to manage_course_offering_path(@course_offering), notice: "Sent #{registration.person.name} their confirmation again."
    end

    def cancel_registration
      registration = @course_offering.course_registrations.find(params[:registration_id])

      if registration.confirmed? || registration.pending?
        was_confirmed = registration.confirmed?
        registration.cancel!
        CourseRegistrationMailer.removed(registration).deliver_later if was_confirmed
        redirect_to manage_course_offering_path(@course_offering), notice: "#{registration.person.name} has been removed from the course."
      else
        redirect_to manage_course_offering_path(@course_offering), alert: "This registration cannot be cancelled."
      end
    end

    # A student moves to another run of the same course, with what they paid.
    def move_registration
      registration = @course_offering.course_registrations.find(params[:registration_id])
      to = CourseRegistrationMove.destinations(@course_offering).find { |run| run.id.to_s == params[:to].to_s }
      result = to ? CourseRegistrationMove.call(registration, to: to) : CourseRegistrationMove::Result.new(false, "Choose a run to move them to.")
      if result.ok?
        redirect_to manage_course_offering_path(@course_offering), notice: "#{registration.person.name} moved to the #{helpers.course_run_words(to).sub(/\ARun/, 'run')}."
      else
        redirect_to manage_course_offering_path(@course_offering), alert: result.error
      end
    end

    def refund_registration
      registration = @course_offering.course_registrations.find(params[:registration_id])

      result = CourseRegistrationRefundService.call(registration, keep_fees: params[:keep_fees] == "1")
      if result.ok?
        notice = registration.stripe_refund_id.present? ?
          "#{registration.person.name} has been refunded and removed." :
          "#{registration.person.name} has been marked as refunded."
        redirect_to manage_course_offering_path(@course_offering), notice: notice
      else
        redirect_to manage_course_offering_path(@course_offering), alert: result.error
      end
    end

    def enable_questionnaire
      if @course_offering.questionnaire.present?
        redirect_to manage_edit_course_offering_path(@course_offering, tab: 3), notice: "Questionnaire is already enabled."
        return
      end

      questionnaire = Questionnaire.create!(
        organization: Current.organization,
        title: "#{@course_offering.title} - Registration Questionnaire",
        accepting_responses: true
      )

      @course_offering.update!(questionnaire: questionnaire, delivery_mode: "immediate")

      redirect_to manage_form_contacts_questionnaire_path(questionnaire),
                  notice: "Questionnaire created. Add your questions below."
    end

    def disable_questionnaire
      @course_offering.update!(questionnaire: nil, delivery_mode: nil, delivery_delay_minutes: nil, delivery_scheduled_at: nil)
      redirect_to manage_edit_course_offering_path(@course_offering, tab: 3), notice: "Questionnaire disabled."
    end

    def send_questionnaire
      unless @course_offering.questionnaire.present?
        redirect_to manage_edit_course_offering_path(@course_offering, tab: 3), alert: "No questionnaire configured."
        return
      end

      count = 0
      @course_offering.course_registrations.where(status: :confirmed).find_each do |registration|
        next if @course_offering.questionnaire.questionnaire_invitations.exists?(invitee: registration.person, context: @course_offering)

        CourseQuestionnaireDeliveryJob.perform_later(registration.id)
        count += 1
      end

      redirect_to manage_course_offering_path(@course_offering),
                  notice: "Questionnaire queued for #{count} #{'registrant'.pluralize(count)}."
    end

    def questionnaire
      @questionnaire = @course_offering.questionnaire
      @available_questionnaires = Current.organization.questionnaires.active.order(:title)

      if @questionnaire
        @context_invited = @questionnaire.questionnaire_invitations.where(context: @course_offering).count
        @context_responded = @questionnaire.questionnaire_responses.where(context: @course_offering).count
        @context_responses = @questionnaire.questionnaire_responses
          .where(context: @course_offering)
          .includes(:respondent)
          .order(created_at: :desc)

        @email_draft = @course_offering.email_draft || @course_offering.build_email_draft(
          title: "Please complete a questionnaire",
          body: '<p>Hi {{person_name}},</p><p>Please fill out the following questionnaire:</p><p><a href="{{questionnaire_url}}">{{questionnaire_title}}</a></p>'
        )
      end
    end

    def update_questionnaire_settings
      if params[:questionnaire_id] == ""
        # Unlinking questionnaire — also remove the saved email draft
        @course_offering.email_draft&.destroy
        @course_offering.update!(questionnaire: nil, delivery_mode: nil, delivery_delay_minutes: nil, delivery_scheduled_at: nil)
        redirect_to manage_course_offering_questionnaire_path(@course_offering), notice: "Questionnaire unlinked."
        return
      end

      updates = {}
      if params[:questionnaire_id].present?
        questionnaire = Current.organization.questionnaires.find(params[:questionnaire_id])
        updates[:questionnaire_id] = questionnaire.id
      end
      updates[:delivery_mode] = params[:delivery_mode] if params[:delivery_mode].present?
      updates[:delivery_delay_minutes] = params[:delivery_delay_minutes] if params[:delivery_delay_minutes].present?
      updates[:delivery_scheduled_at] = params[:delivery_scheduled_at] if params[:delivery_scheduled_at].present?

      @course_offering.update!(updates)

      # Save email draft if provided
      if params[:email_draft].present?
        draft = @course_offering.email_draft || @course_offering.build_email_draft
        draft.update!(title: params[:email_draft][:title], body: params[:email_draft][:body])
      end

      redirect_to manage_course_offering_questionnaire_path(@course_offering), notice: "Questionnaire settings updated."
    end

    private

    # Confirmed students, alphabetical.
    def students
      @course_offering.course_registrations.confirmed.includes(:person).sort_by { |r| r.person.name.to_s.downcase }
    end


    # A run is "awaiting payout" when it is over, has taken money, and its
    # share hasn't been sent to a payout run yet. A run with a session still
    # to come is not listed (Tim, 2026-12-24: "It shouldn't be doing the
    # payout until it's completed"): people can still register, and a refund
    # would change what is owed.
    #
    # A run paid after each session (CoursePayoutTiming) is listed once a
    # session has ended and what it earned is not yet paid or in a payout run.
    def course_awaiting_payout?(offering)
      if CoursePayoutTiming.each_session?(offering)
        return false unless CoursePayoutTiming.unpaid_cents(offering).positive?

        payout = offering.course_offering_payout
        return payout.nil? || payout.paid? || !PayoutContribution.exists?(source: payout)
      end
      return false if offering.upcoming_sessions.exists?

      has_confirmed =
        if offering.course_registrations.loaded?
          offering.course_registrations.any? { |r| r.status == "confirmed" }
        else
          offering.course_registrations.confirmed.exists?
        end
      return false unless has_confirmed

      payout = offering.course_offering_payout
      return true if payout.nil?
      # A payout marked paid is settled — whether through a Stripe run or recorded
      # as paid another way (e.g. an offline/historical payment). Without this, a
      # course paid outside a run stays "awaiting payout" forever.
      return false if payout.paid?

      !PayoutContribution.exists?(source: payout)
    end

    def load_course_offering
      @course_offering = CourseOffering.find(params[:id]) # rubocop:disable CocoScout/UnscopedFind -- org ownership checked immediately below (production.organization)
      # Verify it belongs to the current organization
      unless @course_offering.production.organization == Current.organization
        redirect_to manage_course_offerings_path, alert: "Course offering not found."
        return
      end
      @production = @course_offering.production
      # Verify user has access to this production
      unless Current.user.accessible_productions.include?(@production)
        redirect_to manage_course_offerings_path, alert: "You do not have access to this course offering."
      end
    end

    def course_offering_params
      permitted = params.require(:course_offering).permit(
        :title, :subtitle, :description,
        :currency, :opens_at, :closes_at,
        :instruction_text, :success_text,
        :instructor_bio, :instructor_preface,
        :delivery_mode, :delivery_delay_minutes, :delivery_scheduled_at,
        :listed_in_directory
      )

      permitted.merge(prices_and_spots_params)
    end

    # The Prices and seats tab: this run's own price, seats, and fees, or
    # its course's (CourseSetup). A switch that is off sends none of its
    # fields, and the run takes the course's value.
    #
    # The course's only run that has not finished has no switch on a
    # setting it has nothing of its own for (CourseOffering#only_run?): the
    # box sends course_prices, course_capacity, or course_fees, and what was
    # entered is the course's (@course_changes, saved by update) and the
    # run's with it.
    def prices_and_spots_params
      raw = params[:course_offering]
      setup = CourseSetup.ensure!(@production)
      attrs = {}
      @course_changes = {}
      only_run = @course_offering.only_run?
      if only_run && raw[:course_prices] == "1" && !@course_offering.own_prices?
        dollars = raw[:price_dollars].to_s.strip
        if dollars.present? && !dollars.to_f.negative?
          attrs[:price_cents] = (dollars.to_f * 100).round
          @course_changes[:price_cents] = attrs[:price_cents]
        end
      end
      if only_run && raw[:course_capacity] == "1" && !@course_offering.own_capacity?
        attrs[:capacity] = raw[:limit_spots] == "1" && raw[:capacity].to_i.positive? ? raw[:capacity].to_i : nil
        @course_changes[:capacity] = attrs[:capacity]
      end
      if only_run && raw[:course_fees] == "1" && @course_offering.fee_mode.blank? && CoursePricing::FEE_MODES.include?(raw[:fee_mode])
        # The same as Courses settings is no setting of the course's own.
        @course_changes[:fee_mode] = raw[:fee_mode] == Current.organization.course_fee_mode ? nil : raw[:fee_mode]
      end
      if raw.key?(:own_prices)
        own = raw[:own_prices] == "1"
        attrs[:own_prices] = own
        dollars = raw[:price_dollars].to_s.strip
        if own && dollars.present? && !dollars.to_f.negative?
          attrs[:price_cents] = (dollars.to_f * 100).round
          attrs[:pricing] = "fixed"
          attrs[:pwyc_amounts] = nil
        elsif !own && setup&.price_cents
          attrs[:price_cents] = setup.price_cents
        end
        attrs.merge!(pricing: setup.pricing, pwyc_amounts: nil, pwyc_another_amount: nil) unless own
      end
      # Pay what you can (Tim, 2026-12-19): saved after the run's other
      # changes (CoursePricingWay), on the run when it has its own prices,
      # else on the course for its only run.
      @pricing_way = nil
      if raw[:pricing] == "pay_what_you_can"
        if raw[:own_prices] == "1"
          @pricing_way = :run
        elsif only_run && raw[:course_prices] == "1" && !@course_offering.own_prices?
          @pricing_way = :course
        end
        attrs.except!(:price_cents, :pricing, :pwyc_amounts) if @pricing_way
        @course_changes.delete(:price_cents) if @pricing_way
      elsif raw[:pricing] == "fixed" && only_run && raw[:course_prices] == "1" && !@course_offering.own_prices?
        @course_changes[:pricing] = "fixed"
      end
      if raw.key?(:own_capacity)
        own = raw[:own_capacity] == "1"
        attrs[:own_capacity] = own
        attrs[:capacity] = if !own then setup&.capacity
        elsif raw[:limit_spots] == "1" && raw[:capacity].to_i.positive? then raw[:capacity].to_i
        end
      end
      if raw.key?(:own_fees)
        attrs[:fee_mode] = raw[:own_fees] == "1" && CoursePricing::FEE_MODES.include?(raw[:fee_mode]) ? raw[:fee_mode] : nil
      end
      # When this run is paid out (CoursePayoutTiming): its own, or the
      # course's. The course's only run saves the course's.
      timing = raw[:payout_timing].to_s
      if raw.key?(:own_payout_timing)
        attrs[:payout_timing] = raw[:own_payout_timing] == "1" && CoursePayoutTiming::WAYS.key?(timing) ? timing : nil
        @payout_timing_changed = true
      elsif only_run && raw[:course_payout_timing] == "1" && !CoursePayoutTiming.own?(@course_offering) && CoursePayoutTiming::WAYS.key?(timing)
        @course_changes[:payout_timing] = timing
        @payout_timing_changed = true
      end
      attrs
    end

    def assign_instructor_to_sessions(course_offering, person = nil)
      person ||= course_offering.instructor_person
      production = course_offering.production
      role = production.roles.find_by(name: "Instructor")
      return unless person && role

      # Add to org if not already
      unless Current.organization.people.exists?(id: person.id)
        Current.organization.people << person
      end

      # Add to talent pool
      pool = production.talent_pool
      unless pool.talent_pool_memberships.exists?(member: person)
        pool.talent_pool_memberships.create!(member: person)
      end

      # Assign to this run's sessions only
      course_offering.sessions.find_each do |show|
        ShowPersonRoleAssignment.find_or_create_by!(
          show: show,
          assignable: person,
          role: role
        )
      end
    end

    def manage_instructor_team_membership(course_offering, person_ids = nil)
      production = course_offering.production
      organization = production.organization
      people = if person_ids
        Person.where(id: person_ids)
      else
        course_offering.instructor_people.to_a
      end

      if course_offering.instructor_on_team?
        people.each do |person|
          next unless person.user.present?

          OrganizationRole.find_or_create_by!(
            user: person.user,
            organization: organization
          ) { |or_role| or_role.company_role = "member"; or_role.person = person }

          ProductionPermission.find_or_create_by!(
            user: person.user,
            production: production
          ) { |pp| pp.role = "manager" }

          setting = ProductionNotificationSetting.find_or_create_by!(
            user: person.user,
            production: production
          ) { |ns| ns.enabled = true }
          setting.update!(enabled: true) unless setting.enabled?
        end
      else
        people.each do |person|
          next unless person.user.present?

          ProductionPermission.where(
            user: person.user,
            production: production
          ).destroy_all
          ProductionNotificationSetting.where(
            user: person.user,
            production: production
          ).destroy_all

          remaining = ProductionPermission.joins(:production)
            .where(user: person.user, productions: { organization_id: organization.id })
            .exists?
          unless remaining
            OrganizationRole.where(user: person.user, organization: organization, company_role: "member").destroy_all
          end
        end
      end
    end

    def expand_recurring_sessions(rule)
      start_date = Date.parse(rule["start_date"])
      end_date = Date.parse(rule["end_date"])
      time_parts = (rule["time"] || "19:00").split(":")
      hour = time_parts[0].to_i
      minute = time_parts[1].to_i
      day_of_week = (rule["day_of_week"] || 1).to_i
      frequency = rule["frequency"] || "weekly"

      current = start_date
      days_ahead = (day_of_week - current.wday) % 7
      current += days_ahead

      step = frequency == "biweekly" ? 14 : 7
      sessions = []

      while current <= end_date
        sessions << Time.zone.local(current.year, current.month, current.day, hour, minute)
        current += step
      end

      sessions
    end
  end
end
