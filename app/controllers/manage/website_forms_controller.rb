# frozen_string_literal: true

module Manage
  # Organization settings → Integrations → Website forms (Tim, 2026-12-07):
  # forms on the organization's own website that post to CocoScout
  # (WebsiteForm), who each submission is emailed to, and every submission,
  # to read and mark done. The owner's and managers' page, like the rest of
  # the organization's settings. Open on every plan.
  class WebsiteFormsController < Manage::ManageController
    SHOWN = 200

    before_action :set_organization
    before_action :ensure_user_can_manage
    before_action :set_form, except: %i[index create]

    def index
      @forms = @organization.website_forms.order(:created_at)
      @unhandled = WebsiteFormSubmission.unhandled.where(website_form_id: @forms.map(&:id)).group(:website_form_id).count
      @totals = WebsiteFormSubmission.where(website_form_id: @forms.map(&:id)).group(:website_form_id).count
    end

    def create
      form = @organization.website_forms.new(form_params.merge(created_by_user: Current.user))
      if form.save
        redirect_to manage_organization_website_form_path(@organization, form_id: form.id),
                    notice: "Added #{form.name}. Point your form at the address below.", status: :see_other
      else
        redirect_to manage_organization_website_forms_path(@organization), alert: form.errors.full_messages.to_sentence, status: :see_other
      end
    end

    def show
      @submissions = @form.submissions.recent.limit(SHOWN)
      @total = @form.submissions.count
    end

    def update
      if @form.update(form_params)
        redirect_to form_path, notice: "Saved.", status: :see_other
      else
        redirect_to form_path, alert: @form.errors.full_messages.to_sentence, status: :see_other
      end
    end

    def destroy
      @form.destroy!
      redirect_to manage_organization_website_forms_path(@organization),
                  notice: "Removed #{@form.name}. Its address no longer takes posts.", status: :see_other
    end

    # Mark a submission done, or back to do.
    def handle
      submission = @form.submissions.find(params[:submission_id])
      submission.update!(handled_at: params[:done] == "1" ? Time.current : nil)
      redirect_to form_path(anchor: "submission-#{submission.id}"), status: :see_other
    end

    def destroy_submission
      @form.submissions.find(params[:submission_id]).destroy!
      redirect_to form_path, notice: "Deleted.", status: :see_other
    end

    private

    def set_organization
      @organization = Current.user.accessible_organizations.find(params[:id])
    end

    def ensure_user_can_manage
      return if @organization.manageable_by?(Current.user)

      redirect_to manage_organizations_path, alert: "You don't have permission to manage this organization"
    end

    def set_form
      @form = @organization.website_forms.find(params[:form_id])
    end

    def form_params
      raw = params.require(:website_form)
      { name: raw[:name].to_s.squish, recipients: raw[:recipients].to_s, website: raw[:website].to_s }
    end

    def form_path(**options)
      manage_organization_website_form_path(@organization, form_id: @form.id, **options)
    end
  end
end
