# frozen_string_literal: true

module Manage
  module Staffing
    class ShiftsController < Manage::ManageController
      include Manage::SchedulingReturn

      before_action :ensure_org_owner_or_manager
      before_action :set_shift, only: %i[ update destroy assign unassign split merge pay ]

      def create
        @shift = Current.organization.shifts.new(shift_params)
        attach_extra_shows
        saved = ActiveRecord::Base.transaction do
          @shift.save && (apply_additional_roles || true)
        end
        if saved
          assigned_note = assign_initial_person
          redirect_to_scheduling notice: [ "Shift added.", assigned_note ].compact.join(" ")
        else
          redirect_to_scheduling alert: "Couldn't add shift: #{@shift.errors.full_messages.to_sentence}"
        end
      rescue ActiveRecord::RecordNotUnique
        redirect_to_scheduling alert: "There's already a shift for this role at that time."
      rescue ActiveRecord::RecordInvalid => e
        redirect_to_scheduling alert: "Couldn't add shift: #{e.record.errors.full_messages.to_sentence}"
      end

      def update
        was_week = @shift.week_start
        choice_missing = false
        saved = ActiveRecord::Base.transaction do
          done = @shift.update(shift_params) && (apply_additional_roles || true) && (apply_pay_choice || true)
          # "Ask every time": a shift of two roles is not saved until
          # someone chooses what it pays.
          choice_missing = done && params[:shift].key?(:additional_role_ids) && ShiftPay.for(@shift).needs_choice?
          raise ActiveRecord::Rollback if choice_missing

          done
        end
        if choice_missing
          redirect_to_scheduling alert: "Choose what this shift pays before saving: it covers more than one role."
        elsif saved
          record_week_move(was_week) if @shift.week_start != was_week
          redirect_to_scheduling notice: "Shift updated."
        else
          redirect_to_scheduling alert: "Couldn't update shift: #{@shift.errors.full_messages.to_sentence}"
        end
      rescue ActiveRecord::RecordNotUnique
        redirect_to_scheduling alert: "There's already a shift for this role at that time."
      rescue ActiveRecord::RecordInvalid => e
        redirect_to_scheduling alert: "Couldn't update shift: #{e.record.errors.full_messages.to_sentence}"
      end

      # What a shift of more than one role pays, for the edit window: worked
      # out for the roles ticked there (before anything is saved) and the
      # choice made so far. One line per person on the shift.
      def pay
        role_ids = ([ @shift.house_role_id ] + Array(params[:role_ids]).map(&:to_i)).uniq
        roles = Current.organization.house_roles.where(id: role_ids).index_by(&:id).values_at(*role_ids).compact
        choice = params[:pay_way].present? ? ShiftPay.choice_from(params, Current.organization) : @shift.pay_choice
        people = @shift.shift_assignments.includes(:person).select(&:active?).map(&:person)
        chosen = people.select { |person| person.id == params[:person_id].to_i }
        people = chosen if chosen.any?
        members = Current.organization.organization_staff_members.where(person_id: people.map(&:id)).includes(:staff_role_qualifications).index_by(&:person_id)
        pays = people.map { |person| [ person, ShiftPay.new(organization: Current.organization, roles: roles, member: members[person.id], choice: choice) ] }
        pays = [ [ nil, ShiftPay.new(organization: Current.organization, roles: roles, choice: choice) ] ] if pays.empty?
        render partial: "manage/staffing/shift_pay", locals: { pays: pays, open: params[:open] == "1" }
      end

      def destroy
        @shift.shift_assignments.each { |a| StaffScheduleRemoval.record!(a, shift: @shift) }
        @shift.destroy!
        redirect_to_scheduling notice: "Shift removed."
      end

      def assign
        person_id = params[:person_id].to_i
        person = Current.organization.people.find_by(id: person_id)
        unless person
          redirect_to_scheduling(alert: "Person not found in this organization.") and return
        end
        # Only allow assigning if the person is on staff and qualified for the role.
        unless qualified_for_shift?(person, @shift)
          redirect_to_scheduling(alert: "That person isn't on staff or isn't qualified for this role.") and return
        end

        next_position = (@shift.shift_assignments.maximum(:position) || 0) + 1
        assignment = @shift.shift_assignments.new(person: person, position: next_position)
        if assignment.save
          # Put on by hand while someone couldn't make it: that covers the shift.
          covered = ShiftVacancy.fill_from_assignment!(assignment, by: Current.user)
          covered_note = covered ? " That covers the shift #{covered.vacated_by.name} couldn't make.#{told_note(assignment)}" : ""
          redirect_to_scheduling notice: "Assigned #{person.name}.#{covered_note}#{availability_note(person, @shift)}"
        else
          redirect_to_scheduling alert: assignment.errors.full_messages.to_sentence.presence || "Couldn't assign."
        end
      end

      def unassign
        assignment = @shift.shift_assignments.find_by(person_id: params[:person_id])
        if assignment
          name = assignment.person.name
          StaffScheduleRemoval.record!(assignment, shift: @shift)
          # Removing the one who couldn't make it closes the hole, with no notice.
          assignment.active_vacancy&.cancel!(by: Current.user) if assignment.declined?
          assignment.destroy!
          redirect_to_scheduling notice: "Removed #{name} from this shift."
        else
          redirect_to_scheduling alert: "Assignment not found."
        end
      end

      # Split a shift into N segments. The Split modal sends params[:segments]
      # as an array of { starts_at, ends_at } pairs. The first segment replaces
      # the original (so existing assignments stay on it); subsequent segments
      # are created as new shifts. If no segments are sent (e.g. a future
      # programmatic caller), falls back to splitting in half at the midpoint.
      # Merge this shift with one or more chosen same-role shifts (shift_ids) into
      # a single shift spanning them all, absorbing everyone's assignments.
      def merge
        ids = Array(params[:shift_ids]).map(&:to_i).reject(&:zero?)
        others = Current.organization.shifts
          .where(id: ids, house_role_id: @shift.house_role_id)
          .where.not(id: @shift.id)
          .to_a
        if others.empty?
          redirect_to_scheduling(alert: "Pick at least one shift to merge.") and return
        end

        all_shifts = [ @shift ] + others
        new_start = all_shifts.map(&:starts_at).min
        new_end   = all_shifts.map(&:ends_at).max
        # The shows the merged shift will cover (its own source + all the others).
        extra_shows = all_shifts.flat_map(&:covered_shows).uniq.reject { |s| s == @shift.source }
        # Read before anything moves: each shift's extra roles, pinned to the
        # shows that shift covered. Otherwise a manager "also covers" on one
        # show's shift would spread to every show in the merge.
        role_ids, show_ids_by_role = merged_additional_roles(all_shifts)

        ActiveRecord::Base.transaction do
          seen = @shift.shift_assignments.pluck(:person_id).to_set
          pos = @shift.shift_assignments.maximum(:position) || 0
          others.each do |o|
            o.shift_assignments.order(:position).each do |a|
              next if seen.include?(a.person_id)
              seen << a.person_id
              pos += 1
              @shift.shift_assignments.create!(person_id: a.person_id, position: pos,
                                               notified_at: a.notified_at, accepted_at: a.accepted_at, declined_at: a.declined_at)
            end
          end
          @shift.update!(starts_at: new_start, ends_at: new_end)
          others.each { |o| carry_vacancies(o, @shift) }
          others.each(&:destroy!)
          @shift.shows = extra_shows if extra_shows.any?
          @shift.reload.assign_additional_roles!(role_ids, show_ids_by_role)
        end
        redirect_to_scheduling notice: "Merged #{all_shifts.size} shifts."
      rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => e
        redirect_to_scheduling alert: "Couldn't merge: #{e.message}"
      end

      def split
        return split_into_shows if params[:by_show].present?

        segments = parse_segments(params[:segments])

        if segments.size < 2
          # Fallback: split in half at the midpoint
          midpoint = @shift.starts_at + ((@shift.ends_at - @shift.starts_at) / 2)
          segments = [
            { starts_at: @shift.starts_at, ends_at: midpoint },
            { starts_at: midpoint, ends_at: @shift.ends_at }
          ]
        end

        segments.each do |seg|
          if seg[:ends_at] <= seg[:starts_at]
            redirect_to_scheduling(alert: "Each segment must end after it starts.") and return
          end
        end

        ActiveRecord::Base.transaction do
          @shift.update!(starts_at: segments.first[:starts_at], ends_at: segments.first[:ends_at])
          segments[1..].each do |seg|
            Current.organization.shifts.create!(
              house_role_id: @shift.house_role_id,
              source_type: @shift.source_type,
              source_id: @shift.source_id,
              starts_at: seg[:starts_at],
              ends_at: seg[:ends_at],
              required_count: @shift.required_count,
              coverage_mode: @shift.coverage_mode,
              renter_name: @shift.renter_name,
              notes: @shift.notes
            )
          end
        end
        redirect_to_scheduling notice: "Split into #{segments.size} shifts."
      rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => e
        redirect_to_scheduling alert: "Couldn't split: #{e.message}"
      end

      private

      # Every action here goes back to the page the manager is already on, which
      # lets Turbo morph it in place instead of re-rendering. See
      # Manage::SchedulingReturn for why the URL has to match exactly.
      def redirect_to_scheduling(notice: nil, alert: nil)
        redirect_to scheduling_return_url, notice: notice, alert: alert
      end

      def on_staff?(person)
        OrganizationStaffMember.active.exists?(organization: Current.organization, person: person)
      end

      def qualified_for_shift?(person, shift)
        member = OrganizationStaffMember.active.find_by(organization: Current.organization, person: person)
        member.present? && member.house_role_ids.include?(shift.house_role_id)
      end

      # The add-shift modal can name a person to put straight onto the new
      # shift. Optional — an unassigned shift is perfectly valid — and guarded
      # by the same staff/qualification rule as assign, except for "Someone
      # else" (anyone=1): anyone on staff, picked for a role they aren't on
      # (Tim, 2026-10-16).
      def assign_initial_person
        person_id = params[:person_id].to_i
        return nil if person_id.zero?

        person = Current.organization.people.find_by(id: person_id)
        return "Couldn't assign: person not found." unless person

        allowed = params[:anyone] == "1" ? on_staff?(person) : qualified_for_shift?(person, @shift)
        return "Couldn't assign #{person.name}: not on staff or not qualified for this role." unless allowed

        @shift.shift_assignments.create!(person: person, position: 1)
        "Assigned #{person.name}.#{availability_note(person, @shift)}"
      rescue ActiveRecord::RecordInvalid => e
        "Couldn't assign #{person&.name}: #{e.message}"
      end

      # Cover picked by hand is notified at once, not at the next Notify
      # updates (Tim, 2026-11-10), and the page says which it was. The word is
      # always "notified", never "told", and "them", never a guessed "her".
      def told_note(assignment)
        first = assignment.person.name.to_s.split.first
        if StaffScheduleNotices.tell_new_shift!(assignment) then " #{first} has been notified."
        elsif assignment.person.user.nil? then " #{first} doesn't have a CocoScout login, so you'll need to tell them directly, outside of CocoScout."
        else " #{first} will be notified when you publish the week."
        end
      end

      # Assigning never refuses someone for what they said about their
      # availability — the manager may know better — but it doesn't stay quiet
      # about it either: " Note: Available from 8:30 PM, misses the first 1h 30m
      # (their usual Friday)."
      def availability_note(person, shift)
        verdict = StaffAvailabilityResolver.new([ person.id ], from: shift.starts_at.to_date, to: shift.ends_at.to_date)
                                           .verdict(person.id, shift.starts_at, shift.ends_at)
        verdict.flagged? ? " Note: #{StaffAvailabilityWording.detail(verdict)}" : ""
      end

      # Split a merged show-based shift back into one shift per show it covers —
      # each anchored to its show with that show's hours. The first show's shift
      # reuses this record (so existing assignments stay on it); the rest are new,
      # empty shifts to staff per show.
      def split_into_shows
        shows = @shift.covered_shows
        if shows.size < 2
          redirect_to_scheduling(alert: "This shift only covers one show.") and return
        end

        # Extra roles pinned to one show follow that show onto its own shift;
        # ones covering every show stay on the first, as they always did.
        scoped = @shift.shift_additional_roles.to_a
        everywhere = scoped.select(&:all_shows?).map(&:house_role_id)
        by_show = scoped.reject(&:all_shows?).group_by(&:show_id).transform_values { |rows| rows.map(&:house_role_id) }

        ActiveRecord::Base.transaction do
          first = shows.first
          @shift.update!(source: first, starts_at: first.date_and_time, ends_at: first.ends_at)
          @shift.shift_shows.destroy_all # back to a single-show shift
          @shift.reload.assign_additional_roles!((everywhere + by_show.fetch(first.id, [])).uniq)
          shows[1..].each do |show|
            split = Current.organization.shifts.create!(
              house_role_id: @shift.house_role_id,
              source: show,
              starts_at: show.date_and_time,
              ends_at: show.ends_at,
              required_count: @shift.required_count,
              coverage_mode: @shift.coverage_mode,
              renter_name: @shift.renter_name,
              notes: @shift.notes
            )
            split.assign_additional_roles!(by_show.fetch(show.id, []))
          end
        end
        redirect_to_scheduling notice: "Split into #{shows.size} per-show shifts."
      rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => e
        redirect_to_scheduling alert: "Couldn't split: #{e.message}"
      end

      # A merge copies the rows across, declined ones included, so the
      # vacancies around them come too (a merge is never cover). One whose
      # row didn't carry, or whose person the merged shift already has an
      # active vacancy for, closes quietly.
      def carry_vacancies(from, to)
        from.shift_vacancies.each do |vacancy|
          carried = to.shift_assignments.declined.exists?(person_id: vacancy.vacated_by_id)
          doubled = to.shift_vacancies.active.exists?(vacated_by_id: vacancy.vacated_by_id)
          if vacancy.active? && (!carried || doubled)
            vacancy.cancel!(by: Current.user)
          else
            vacancy.update!(shift_id: to.id)
          end
        end
      end

      # If this assignment was already notified to the person, log a pending
      # "shift removed" notice so the next targeted Notify updates tells them.
      # A told shift moved to another week: for everyone told, it's no longer
      # scheduled in the week they were told about, and new in the week it
      # landed in (told there at that week's Notify updates, or seen on My
      # Shifts if it's published).
      def record_week_move(was_week)
        @shift.shift_assignments.active.where.not(notified_at: nil).includes(:person).each do |assignment|
          Current.organization.staff_schedule_removals.create!(
            person_id: assignment.person_id,
            shift_starts_at: assignment.told_starts_at || @shift.attribute_before_last_save(:starts_at),
            shift_ends_at: assignment.told_ends_at,
            shift_label: assignment.told_role_label.presence || @shift.role_label,
            location_name: assignment.told_location_name.presence || @shift.location_name
          )
          assignment.update!(notified_at: nil, told_starts_at: nil, told_ends_at: nil, told_role_label: nil, told_location_name: nil)
        end
      end

      def set_shift
        @shift = Current.organization.shifts.find(params[:id])
      end

      # "Also covers" roles are deliberately not mass-assigned: a role can now be
      # scoped to some of the shows a shift covers, which a flat id list can't
      # say. apply_additional_roles handles them after the shift is saved.
      def shift_params
        params.require(:shift).permit(
          :house_role_id, :starts_at, :ends_at, :required_count,
          :coverage_mode, :renter_name, :notes, :source_type, :source_id
        )
      end

      # The "also covers" set from the form: which roles, and — on a shift that
      # covers several shows — which of those shows each role applies to. Only
      # touched when the form sent the set at all (the modal always does, with a
      # blank so unchecking everything still arrives).
      def apply_additional_roles
        raw = params[:shift]
        return unless raw.key?(:additional_role_ids)

        role_ids = Array(raw[:additional_role_ids]).map(&:to_s).reject(&:blank?).map(&:to_i).uniq
        # Only the org's own roles — a posted id from anywhere else is dropped.
        role_ids &= Current.organization.house_roles.where(id: role_ids).pluck(:id)

        # { role_id => [show_id, ...] } for the roles the modal offered scoping
        # on. The show ids are narrowed to the shift's own shows in the model.
        scoped = raw[:additional_role_show_ids]
        scoped = scoped.respond_to?(:to_unsafe_h) ? scoped.to_unsafe_h : (scoped || {})
        show_ids_by_role = scoped.to_h.each_with_object({}) do |(role_id, show_ids), h|
          h[role_id.to_i] = Array(show_ids).map(&:to_s).reject(&:blank?).map(&:to_i)
        end

        @shift.assign_additional_roles!(role_ids, show_ids_by_role)
      end

      # The shift's own pay choice, from the edit window (ShiftPay). Kept
      # only while the shift covers more than one role, and only when it is
      # not the organization's rule.
      def apply_pay_choice
        raw = params[:shift]
        if !@shift.reload.doubled?
          @shift.update!(pay_choice: nil) if @shift.pay_choice.present?
        elsif raw.key?(:pay_way)
          @shift.update!(pay_choice: ShiftPay.choice_from(raw, Current.organization))
        end
      end

      # The extra roles a merge should end up with: every source shift's roles,
      # each pinned to the shows its own shift covered. Returns [role_ids,
      # { role_id => show_ids }] for Shift#assign_additional_roles!, which
      # collapses a role back to "every show" when it ends up covering them all.
      # Shifts with no shows (house shifts, free-standing) carry their roles
      # across unscoped — there's nothing to pin them to.
      def merged_additional_roles(shifts)
        role_ids = []
        show_ids_by_role = Hash.new { |h, k| h[k] = [] }
        unscoped = Set.new

        shifts.each do |shift|
          own_show_ids = shift.covered_shows.map(&:id)
          shift.shift_additional_roles.each do |row|
            next if row.house_role_id == @shift.house_role_id

            role_ids << row.house_role_id
            if row.show_id
              show_ids_by_role[row.house_role_id] << row.show_id
            elsif own_show_ids.any?
              show_ids_by_role[row.house_role_id].concat(own_show_ids)
            else
              unscoped << row.house_role_id
            end
          end
        end

        pinned = show_ids_by_role.to_h.except(*unscoped).transform_values(&:uniq)
        [ role_ids.uniq, pinned ]
      end

      # Extra shows this shift covers beyond its source anchor — the Add-shift
      # modal's multi-show checklist. Same shape merge produces: the earliest
      # show is the source, the rest live in shift_shows. Deliberately not in
      # shift_params so the ids are scoped to the org here, never mass-assigned.
      def attach_extra_shows
        ids = Array(params[:shift][:show_ids]).map(&:to_s).reject(&:blank?).uniq
        return if ids.empty? || @shift.source_type != "Show" || @shift.source_id.blank?
        @shift.shows = ::Show.joins(:production)
                             .where(productions: { organization_id: Current.organization.id })
                             .where(id: ids)
                             .where.not(id: @shift.source_id)
                             .to_a
      end

      # Coerce the segments param into [{ starts_at: Time, ends_at: Time }, ...].
      # Rejects anything unparseable so split fails cleanly instead of crashing.
      def parse_segments(raw)
        return [] unless raw.is_a?(Array) || raw.respond_to?(:to_unsafe_h)
        list = raw.is_a?(Array) ? raw : raw.values
        list.map { |seg|
          begin
            { starts_at: Time.zone.parse(seg[:starts_at] || seg["starts_at"]),
              ends_at:   Time.zone.parse(seg[:ends_at]   || seg["ends_at"]) }
          rescue ArgumentError, TypeError
            nil
          end
        }.compact
      end
    end
  end
end
