# frozen_string_literal: true

module Manage
  # A course's instructors (CourseInstructors): the people who teach every
  # run of the course, unless a run or one of its dates has its own. Set on
  # the course's own page, next to its prices and seats.
  class CourseInstructorsController < Manage::ManageController
    before_action :ensure_user_is_manager
    before_action :set_course

    def create
      # An instructor can be anyone on CocoScout, found by the People Picker
      # (PersonSearch); teaching here makes them one of the organization's people.
      person = Person.find_by(id: params[:person_id]) # rubocop:disable CocoScout/UnscopedFind -- the picker searches all of CocoScout, as the run's instructor picker does
      return back(alert: "Choose a person to add.") unless person

      CourseInstructors.add!(@production, person)
      back(notice: "#{person.name} teaches #{@production.name}. Every run that uses the course's instructors has them now.")
    end

    def update
      row = @production.course_instructors.find_by!(person_id: params[:person_id])
      pay = CourseInstructors.pay_from_form(params[:payout_type], params[:payout_value])
      return back(alert: "Enter a percentage from 1 to 100.") if pay[:payout_type] == "percentage" && !pay[:payout_percentage].to_f.between?(0.01, 100)

      row.update!(pay)
      CourseInstructors.copy_to_runs!(@production)
      back(notice: "Saved. #{row.person.name}: #{row.pay_words.downcase_first}.")
    end

    def destroy
      row = @production.course_instructors.find_by!(person_id: params[:person_id])
      CourseInstructors.remove!(@production, row.person_id)
      back(notice: "#{row.person.name} no longer teaches #{@production.name}.")
    end

    private

    def set_course
      @production = Current.user.accessible_productions.courses.where(organization_id: Current.organization.id).find(params[:production_id])
    end

    def back(**flash)
      redirect_to manage_course_setup_path(@production, section: "instructors"), **flash
    end
  end
end
