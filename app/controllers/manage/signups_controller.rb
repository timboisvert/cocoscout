# frozen_string_literal: true

module Manage
  class SignupsController < Manage::ManageController
    before_action :set_production, except: [ :org_index ]
    before_action :check_production_access, except: [ :org_index ]
    before_action :check_not_third_party, except: [ :org_index ]

    # GET /signups (org-wide): one row per audition or sign-up (Tim,
    # 2026-11-20), with the New window for each (1.5.3, Tim 2026-12-19).
    # Filters: ?show=auditions|forms|closed. ?new=audition|signup opens a
    # New window.
    def org_index
      @productions = Current.user.accessible_productions.castable
                            .includes(posters: { image_attachment: :blob })
                            .order(:name)
      @auditions = visible_auditions
      @to_review = AuditionsToReview.for(user: Current.user, auditions: @auditions)
      overview = SignupsOverview.new(productions: @productions, auditions: @auditions, to_review: @to_review, path_for: lambda { |kind, record|
        kind == :form ? manage_signups_form_path(record.production, record) : manage_audition_path(record)
      })

      # Archived sign-ups, to restore: only those of productions they manage.
      @archived = SignUpForm.where(production: @productions.select { |production| Current.user.manager_for_production?(production) })
                            .archived.includes(:production).order(archived_at: :desc).to_a
      @show = %w[auditions forms closed archived].include?(params[:show]) ? params[:show] : "all"
      @counts = { "all" => overview.current.size, "auditions" => overview.current.count(&:audition?),
                  "forms" => overview.current.count(&:form?), "closed" => overview.closed.size, "archived" => @archived.size }
      @rows =
        case @show
        when "auditions" then overview.current.select(&:audition?)
        when "forms" then overview.current.select(&:form?)
        when "closed" then overview.closed
        when "archived" then []
        else overview.current
        end
      @any_rows = overview.rows.any? || @archived.any?
      @can_create_audition = helpers.manages_any_production? || can_create_organizations_audition?
      @audition_productions = @productions.select { |production| Current.user.manager_for_production?(production) }
      @new = %w[audition signup].include?(params[:new]) ? params[:new] : nil
    end

    # GET /signups/:production_id: one list for the whole organization now
    # (1.5.3), so a production's old address opens it.
    def index
      redirect_to manage_signups_path
    end

    private

    # The auditions this person can open: their productions', and the
    # organization's own when they may open Sign-ups or review one.
    def visible_auditions
      return AuditionCycle.none unless Current.organization

      ids = Current.organization.audition_cycles.where(production_id: @productions.map(&:id)).pluck(:id)
      own = Current.organization.audition_cycles.where(production_id: nil)
      ids += if OrganizationAccess.allows?(Current.user, Current.organization, "signups", :view) || Current.user.manager?
               own.pluck(:id)
      elsif Current.user.person
               own.where(active: true).joins(:audition_reviewers).where(audition_reviewers: { person_id: Current.user.person.id }).pluck(:id)
      else
               []
      end
      AuditionCycle.where(id: ids)
    end

    def can_create_organizations_audition?
      Current.user.manager? || OrganizationAccess.allows?(Current.user, Current.organization, "signups", :manage)
    end
    helper_method :can_create_organizations_audition?

    def set_production
      unless Current.organization
        redirect_to select_organization_path, alert: "Please select an organization first."
        return
      end
      @production = Current.organization.productions.find(params.require(:production_id))
      sync_current_production(@production)
    end

    def check_not_third_party
      if @production.type_third_party?
        redirect_to manage_shows_path(@production), alert: "Sign-ups are not available for third-party productions"
      end
    end
  end
end
