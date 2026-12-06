# frozen_string_literal: true

module Manage
  # The courses another organization runs with this one under a contract
  # (CoursesWithYou; Tim, 2026-12-06): what Courses opens as until the
  # organization has courses of its own, and a section of its Courses page
  # once it does. Each run has a page: where registration stands, its
  # sessions, and who has registered. Read-only: prices, registrations, and
  # refunds are the other organization's. For the organization's owners and
  # managers, and for a person on the contract.
  class CoursesWithYouController < Manage::ManageController
    def index
      @contracts = CoursesWithYou.contracts_for(Current.user, Current.organization).includes(:organization, :production).order(created_at: :desc).to_a
      return redirect_to(manage_path) if @contracts.empty?

      @runs = @contracts.to_h { |contract| [ contract.id, CoursesWithYou.runs(contract) ] }
      # A page under its own courses, or what Courses opens as until it has some.
      @own = Current.user.accessible_productions.courses.exists?
    end

    def show
      contracts = CoursesWithYou.contracts_for(Current.user, Current.organization)
      offering = CourseOffering.where(contract_id: contracts.select(:id), status: CoursesWithYou::RUN_STATUSES).find_by(id: params[:id])
      return redirect_to(manage_courses_with_you_path, alert: "That course isn't available.") if offering.nil?

      @run = CoursesWithYou.run(offering)
      @contract = @run.contract
      @students = CoursesWithYou.students(@run)
      @payee = @contract.payee_among?(Current.user.people.pluck(:id))
      @own = Current.user.accessible_productions.courses.exists?
    end
  end
end
