# frozen_string_literal: true

module My
  class DashboardController < ApplicationController
    include ShowsWhatsNew

    def index
      # Someone already signed in when their organization was made opens it
      # from here, once (ContractLanding).
      if (first_visit = first_visit_path_for(Current.user) || contract_to_place_path_for(Current.user))
        return redirect_to(first_visit)
      end

      set_whats_new("performers")

      # Everything on their calendar comes from the one list (MyCalendar),
      # which Sync my calendar reads too.
      all_calendar_types = MyCalendar::TYPES
      @event_type_filter = params[:event_type].present? ? params[:event_type].split(",") : all_calendar_types
      @calendar_scope = params[:scope].presence || "my_assignments"
      calendar = MyCalendar.new(Current.user, types: @event_type_filter, scope: @calendar_scope,
                                              entities: params[:entity].presence&.split(","))

      @people = calendar.people
      @all_profiles = @people # alias for backward compatibility with view
      @person = Current.user.person # primary person for vacancy links
      people_ids = @people.map(&:id)
      @productions = calendar.productions
      @entity_filter = calendar.entities

      # === Calendar data ===
      # Determine month to display
      @current_month = params[:month] ? Date.parse(params[:month]).in_time_zone.beginning_of_month : Time.current.beginning_of_month
      cal_end = 12.months.from_now.end_of_month
      real_current_month = Time.current.beginning_of_month

      # In the final stretch of a month, a single-month grid hides the weekend
      # that spills into next month. Fold this month and the next into one view
      # (starting at the current week); the forward arrow skips the folded
      # month and stepping back from there returns here. Mirrors the manage
      # home calendar.
      days_left_in_month = (Time.current.end_of_month.to_date - Date.current).to_i
      tail_of_month = days_left_in_month < 7
      @calendar_combined = tail_of_month && @current_month == real_current_month

      if tail_of_month && @current_month == real_current_month
        @prev_month = @current_month - 1.month
        @next_month = real_current_month + 2.months          # skip the folded next month
      elsif tail_of_month && @current_month == real_current_month + 2.months
        @prev_month = real_current_month                     # back to the combined this/next view
        @next_month = @current_month + 1.month
      else
        @prev_month = @current_month - 1.month
        @next_month = @current_month + 1.month
      end
      @can_go_prev = @prev_month >= Time.current.beginning_of_month
      @can_go_next = @next_month <= cal_end

      # The last month rendered in the grid — two months when combined.
      @calendar_last_month = @calendar_combined ? (real_current_month + 1.month) : @current_month

      # Nav-arrow labels: an arrow pointing at the combined view names both months.
      combined_short = "#{real_current_month.strftime('%b')} / #{(real_current_month + 1.month).strftime('%b')}"
      @prev_month_label = (tail_of_month && @prev_month == real_current_month) ? combined_short : @prev_month.strftime("%b")
      @next_month_label = (tail_of_month && @next_month == real_current_month) ? combined_short : @next_month.strftime("%b")

      # Heading: "August / September 2026" when combined, else "August 2026".
      @calendar_heading =
        if @calendar_combined
          if @current_month.year == @calendar_last_month.year
            "#{@current_month.strftime('%B')} / #{@calendar_last_month.strftime('%B %Y')}"
          else
            "#{@current_month.strftime('%B %Y')} / #{@calendar_last_month.strftime('%B %Y')}"
          end
        else
          @current_month.strftime("%B %Y")
        end

      @calendar_events = calendar.events

      @events_by_date = @calendar_events.group_by { |e| e[:date] }

      # Group events by month for month navigation
      @events_by_month = @calendar_events.group_by { |e| e[:date].beginning_of_month }

      # Get events for the displayed range (two months when combined)
      month_start_date = @current_month.to_date
      month_end_date = (@calendar_last_month || @current_month).end_of_month.to_date
      @month_events = @calendar_events
        .select { |e| e[:date] >= month_start_date && e[:date] <= month_end_date }
        .sort_by { |e| e[:time] }

      # === Alert sections (kept from original dashboard) ===

      # Unresolved vacancy invitations
      @pending_vacancy_invitations = RoleVacancyInvitation
        .unresolved
        .where(person_id: people_ids)
        .includes(role_vacancy: [ :role, { show: :production } ])
        .order("shows.date_and_time ASC")

      # Shifts they've been asked to cover, still open.
      @pending_shift_invitations = ShiftVacancyInvitation.unresolved.joins(shift_vacancy: :shift)
        .where(person_id: people_ids)
        .includes(shift_vacancy: { shift: [ :house_role, :organization ] })
        .order("shifts.starts_at ASC")
        .to_a

      # What their contracts with other organizations need now: the same
      # list Home and Contracts show (ContractToDos; Tim, 2026-12-05), in
      # place of two of its lines worked out here by a rule of their own.
      @contract_to_dos = ContractToDos.for_person(Current.user).items

      # Stipend reports to send now (Tim, 2026-12-11): the same panels as
      # My Payments.
      @stipend_reports = StipendPayment.reports_to_send(people_ids)

      # Pending agreement signatures
      @pending_agreements = @productions
        .select(&:agreement_required?)
        .reject { |production| production.agreement_signed_by?(@person) }
        .sort_by(&:name)

      # Staff positions this user still needs to finish onboarding for. Per org —
      # someone can be staff at several organizations, each with its own
      # onboarding to complete. Completion is computed live (accepted + bank).
      @incomplete_staff_onboardings = OrganizationStaffMember.active
        .where(person_id: people_ids)
        .includes(:person, :w9_submissions, organization: :tax_setting)
        .reject(&:onboarding_completed?)
        .sort_by { |m| m.organization.name.to_s.downcase }

      # Staff who owe a signature on their org's (now-)required staff agreement.
      @pending_staff_agreements = OrganizationStaffMember.pending_agreement_signatures(people_ids)

      # Staff who still owe their org a W-9 (people mid-onboarding get it there).
      @pending_w9s = OrganizationStaffMember.pending_w9s(people_ids).select(&:acknowledged?)

      # One-shot greeting after joining an org via its public /join link.
      if flash[:just_joined_organization_id]
        @just_joined_organization = Organization.find_by(id: flash[:just_joined_organization_id])
      end
    end
  end
end
