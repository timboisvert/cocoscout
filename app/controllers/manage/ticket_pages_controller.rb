# frozen_string_literal: true

module Manage
  # "Your ticket page": the settings of the public page an organization has
  # for its dates under contract with other organizations (ContractTicketPage;
  # Newsletters, step 2), for an organization with no box office of its own.
  # On any plan, with ticketing not enabled, so it sits outside the Pro
  # module on purpose. Today's Landing page settings, with what a page
  # without a box office doesn't need taken out (the layout choice and the
  # venue's address).
  #
  # The address is made from the organization's name and can't be changed
  # here (Tim, 2026-12-06: "Not sure we want to allow the contractor to
  # change the URL of their ticket page if they've only got ticketing for
  # their contract-based shows"). An organization with a box office keeps
  # its own settings, and is sent to them.
  class TicketPagesController < Manage::ManageController
    before_action :ensure_org_owner_or_manager
    before_action :set_profile

    def show
      @choices = ContractTicketPage.choices(@profile)
      @page_url = short_link_url(code: ShortLink.canonical_for!(@profile).code) # the short link is the one shared
    end

    def update
      attrs = params.fetch(:ticketing_profile, {}).permit(:welcome_line, :wide_image)
      attrs[:welcome_line] = attrs[:welcome_line].to_s.squish.presence if attrs.key?(:welcome_line)
      attrs.merge!(self.class.contract_dates_attributes(@profile, params))
      @profile.wide_image.purge_later if params[:remove_wide_image] == "1" && @profile.wide_image.attached?
      if @profile.update(attrs)
        redirect_to manage_ticket_page_path, notice: "Your ticket page is saved."
      else
        redirect_to manage_ticket_page_path, alert: @profile.errors.full_messages.to_sentence
      end
    end

    def update_colors
      if @profile.update(HasPageColors.attributes_from(params[:page_colors]))
        redirect_to manage_ticket_page_path, notice: "Page colors saved."
      else
        redirect_to manage_ticket_page_path, alert: @profile.errors.full_messages.to_sentence
      end
    end

    # The switch and the tick per show, as both this page and a box office's
    # Landing page settings send them: contract_dates ("0"/"1") and the
    # contracts ticked (shown_contract_ids). A show that isn't listed in the
    # form keeps its answer.
    def self.contract_dates_attributes(profile, params)
      return {} unless params.key?(:contract_dates)

      listed = Array(params[:listed_contract_ids]).map(&:to_i)
      ticked = Array(params[:shown_contract_ids]).map(&:to_i)
      kept = Array(profile.contract_dates_left_off).map(&:to_i) - listed
      { contract_dates: params[:contract_dates] == "1", contract_dates_left_off: (kept + (listed - ticked)).uniq }
    end

    private

    def set_profile
      return redirect_to(manage_path) unless ContractTicketPage.page?(Current.organization)

      @profile = ContractTicketPage.profile!(Current.organization)
      redirect_to(manage_ticketing_settings_section_path(section: "page")) if @profile.enabled?
    end
  end
end
