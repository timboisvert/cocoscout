# frozen_string_literal: true

# The Scouting Report on the website (newsletters plan, step 5):
#
#   /scouting-report               every sent issue, newest first
#   /scouting-report/12-its-title  one issue, as a reader with no
#                                  organization gets it: fallback words,
#                                  no plan-only paragraphs, nothing counted
#   /scouting-report/stop/:token   the link at the foot of every copy: a
#                                  page with one button, and the address mail
#                                  apps' one-click unsubscribe posts to
#   /scouting-report/open/:feature a button in an issue: signs the reader in
#                                  if they aren't, switches them to the
#                                  organization their copy was written for,
#                                  and opens the feature there
class ScoutingReportsController < ApplicationController
  include OrganizationContext

  allow_unauthenticated_access only: %i[index show stop stopped back_on]
  # The token is the key; a mail app's one-click unsubscribe posts with no
  # session.
  skip_forgery_protection only: %i[stopped back_on]
  before_action :set_reader, only: %i[stop stopped back_on]

  layout :pick_layout

  def index
    @issues = ScoutingReport.issues.limit(200).to_a
  end

  def show
    @issue = ScoutingReport.issues.find_by(id: params[:issue].to_s[/\A\d+/])
    raise ActiveRecord::RecordNotFound unless @issue
    # One address per issue, whatever its subject was when a link was made.
    return redirect_to(ScoutingReport.issue_path(@issue), status: :moved_permanently) unless params[:issue] == ScoutingReport.issue_param(@issue)

    @html = ScoutingReportMailer.web_html(@issue)
    @newer = ScoutingReport.issues.where("sent_at > ?", @issue.sent_at).last
    @older = ScoutingReport.issues.where("sent_at < ?", @issue.sent_at).first
  end

  # The page with one button. Fetching it stops nothing, so a link checker
  # can't stop the report for anyone.
  def stop; end

  def stopped
    @reader.update_column(:scouting_report_stopped_at, Time.current) if @reader.scouting_report_stopped_at.nil?
    # A mail app's one-click unsubscribe wants a plain answer, not a page.
    return head(:ok) if params["List-Unsubscribe"] == "One-Click"

    redirect_to scouting_report_stop_path(token: params[:token], done: 1), status: :see_other
  end

  def back_on
    @reader.update_column(:scouting_report_stopped_at, nil)
    redirect_to scouting_report_stop_path(token: params[:token], back: 1), status: :see_other
  end

  # A feature inside the reader's own organization. Someone not signed in
  # is asked to, and comes back here after.
  def open
    path = ScoutingReport.feature_path(params[:feature])
    return redirect_to(scouting_report_path) unless path

    organization = params[:o].present? ? Organization.find_by(id: params[:o]) : nil
    if organization
      unless organization.manageable_by?(Current.user)
        # Never the organization's name: anyone signed in could try any number.
        return redirect_to(my_dashboard_path, alert: "That button opens #{ScoutingReport::FEATURES.dig(params[:feature], 0)} in an organization this account doesn't manage.")
      end

      switch_organization!(organization.id)
    end
    redirect_to path
  end

  private

  def set_reader
    @reader = ScoutingReport.user_for_stop_token(params[:token]) || raise(ActiveRecord::RecordNotFound)
  end

  # In the app a notification opens an issue inside the app's own frame; on
  # the web these are pages of the website.
  def pick_layout
    turbo_native_app? ? "native" : "home"
  end
end
