# frozen_string_literal: true

module Manage
  # A full run's waitlist and a course's next run list, the organization's
  # side (CourseWaitlist): offer a seat by hand, take someone off, open a
  # run to the next run list one of three ways, and move the people still
  # waiting when a run starts to the next run list.
  class CourseWaitlistsController < Manage::ManageController
    before_action :ensure_user_is_manager
    before_action :set_entry, only: %i[offer destroy]
    before_action :set_run, only: %i[open_to_list move]

    def offer
      run = @entry.course_offering
      return redirect_to(back_path, alert: "Only someone waiting for a run can be offered a seat.") unless run && @entry.waiting?
      return redirect_to(back_path, alert: "This run has no seat to offer. Add seats, or wait for one to come back.") if run.full?

      hours = CourseWaitlist.settings(run.production).hold_hours
      if CourseWaitlist.offer!(@entry)
        redirect_to back_path, notice: "#{@entry.name} is offered a seat, held for #{hours} #{'hour'.pluralize(hours)}. We emailed #{@entry.email}."
      else
        redirect_to back_path, alert: "This run isn't open for registration, so no seat was offered."
      end
    end

    def destroy
      CourseWaitlist.leave!(@entry)
      redirect_to back_path, notice: "#{@entry.name} is off the list."
    end

    # Opens this run to its course's next run list.
    def open_to_list
      count = CourseWaitlist.open_to_list!(@run, way: params[:way].to_s, days: params[:days], hours: params[:hours])
      people = "#{count} #{'person'.pluralize(count)}"
      words = case params[:way]
      when "head_start" then "#{people} on the next run list can register now, #{params[:days].to_i} #{'day'.pluralize(params[:days].to_i)} before everyone else. We emailed them."
      when "in_line" then "Seats are offered to the #{people} on the next run list in line, each held for #{params[:hours].to_i} #{'hour'.pluralize(params[:hours].to_i)}."
      else "We emailed the #{people} on the next run list that registration is open."
      end
      redirect_to manage_course_offering_waitlist_path(@run), notice: words
    rescue CourseWaitlist::Error => e
      redirect_to manage_course_offering_waitlist_path(@run), alert: e.message
    end

    def move
      moved = CourseWaitlist.move_to_next_run_list!(@run)
      redirect_to manage_course_offering_waitlist_path(@run),
                  notice: moved.zero? ? "Everyone waiting was already on the next run list." : "#{moved} #{'person'.pluralize(moved)} moved to #{@run.production.name}'s next run list. We emailed them."
    end

    private

    def courses
      Current.user.accessible_productions.courses.where(organization_id: Current.organization.id)
    end

    def set_entry
      @entry = CourseWaitlistEntry.where(production_id: courses.select(:id)).find_by!(token: params[:token].to_s)
    end

    def set_run
      @run = CourseOffering.where(production_id: courses.select(:id)).find(params[:id])
    end

    def back_path
      @entry.course_offering ? manage_course_offering_waitlist_path(@entry.course_offering) : manage_course_setup_path(@entry.production, section: "next_run_list")
    end
  end
end
