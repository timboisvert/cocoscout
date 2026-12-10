# frozen_string_literal: true

# A course's own public page, which stays up between runs: every run open
# for registration, a full run's waitlist, and the list for its next run
# (CourseWaitlist). A run's own links land here whenever the run is not
# open. A place on a list has its own token address, where the person
# registers in a seat held for them or leaves the list. No sign-in for
# either; a name and an email address join a list.
class CoursePagesController < ApplicationController
  allow_unauthenticated_access
  skip_forgery_protection only: %i[join leave]
  layout "storefront"

  before_action :set_course, only: %i[show join]
  before_action :set_entry, only: %i[place leave]

  def show
    @runs = open_runs
    @place_tokens = Array(session[:course_place_token])
  end

  # Joins a full run's waitlist (run: its short code), or the next run list.
  def join
    if params[:website].present?
      Rails.logger.warn("[CoursePages] honeypot tripped ip=#{request.remote_ip}")
      return redirect_to(course_page_path(key: @production.public_key))
    end

    run = @production.course_offerings.find_by!(short_code: params[:run].to_s.upcase) if params[:run].present?
    entry = CourseWaitlist.join!(@production, offering: run, name: params[:name], email: params[:email])
    redirect_to course_place_path(token: entry.token), notice: "You're on the list. We emailed #{entry.email} to say so."
  rescue CourseWaitlist::Error => e
    redirect_to course_page_path(key: @production.public_key), alert: e.message
  end

  # A place on a list. A seat held for them, or a head start, registers
  # through the run's own page, which reads the place from the session.
  def place
    @run = @entry.course_offering
    session[:course_place_token] = @entry.token if @entry.status.in?(%w[offered invited])
    @ahead = CourseWaitlistEntry.in_line.where(production_id: @production.id, course_offering_id: @entry.course_offering_id).where("position < ?", @entry.position).count if @entry.waiting?
    @can_register = @run && @entry.status.in?(%w[offered invited]) && @run.accepting_from?(@entry)
  end

  def leave
    CourseWaitlist.leave!(@entry)
    redirect_to course_place_path(token: @entry.token), notice: "You've left the list."
  end

  private

  def set_course
    @production = Production.courses.find_by!(public_key: params[:key].to_s.downcase)
    set_storefront
  end

  def set_entry
    @entry = CourseWaitlistEntry.includes(:course_offering, production: :organization).find_by!(token: params[:token].to_s)
    @production = @entry.production
    set_storefront
  end

  def set_storefront
    @storefront_organization = @production.organization
    @storefront_sold_line = "Classes by #{@storefront_organization.name}"
    @storefront_brand = "Class registration by CocoScout"
  end

  # Runs open for registration that haven't closed, soonest first.
  def open_runs
    @production.course_offerings.where(status: "open").includes(:course_registrations).to_a
               .select { |run| run.closes_at.nil? || Time.current <= run.closes_at }
               .sort_by { |run| run.sessions.first&.date_and_time || Time.zone.at(0) }
  end
end
