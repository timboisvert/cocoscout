# frozen_string_literal: true

module Manage
  # Self-serve subscription management for an organization: view the current
  # plan, start a Stripe Checkout to upgrade to Pro, and open the Stripe billing
  # portal to manage/cancel. Restricted to org owners and managers.
  class BillingController < ManageController
    include Manage::ProCheckout

    # #upgrade is informational (the modal explaining a locked feature) — any team
    # member can view it; only owners/managers can actually check out.
    before_action :ensure_org_owner_or_manager, except: :upgrade

    # GET /manage/billing/upgrade/:feature — rich upgrade content for the modal
    # (rendered bare, no layout, for fetch injection).
    def upgrade
      @paywall_feature = params[:feature].to_s.to_sym
      @paywall = Manage::PaidFeatureGate::FEATURE_DETAILS[@paywall_feature]
      return head :not_found if @paywall.nil?

      render partial: "manage/billing/upgrade",
             locals: { paywall: @paywall, feature: @paywall_feature },
             layout: false
    end

    # There is no standalone billing page — billing lives in the Organization's
    # "Billing & Plan" tab. This route only survives to (a) kick straight into
    # checkout when arriving from the org-creation "choose Pro" flow, and
    # (b) redirect any stray links to the canonical tab.
    def show
      @organization = Current.organization

      if params[:upgrade].present? && !@organization.on_paid_plan?
        start_checkout(params[:upgrade])
      else
        redirect_to org_billing_tab_path
      end
    end

    # GET /manage/billing/statements/:id — a monthly CocoScout statement's PDF.
    def statement
      statement = Current.organization.org_statements.find(params[:id])
      return head :not_found unless statement.pdf.attached?

      send_data statement.pdf.download, filename: statement.filename, type: "application/pdf", disposition: "inline"
    end

    # GET /manage/billing/invoices/:id — CocoScout's invoice for one bill
    # (Pro or usage), made fresh as a PDF.
    def invoice
      bill = Current.organization.billing_invoices.find(params[:id])
      send_data InvoicePdf.new(CocoScoutInvoice.document(bill)).render, filename: CocoScoutInvoice.filename(bill),
                                                                         type: "application/pdf", disposition: "inline"
    end

    # PATCH /manage/billing/contacts — who gets the bills, receipts and
    # monthly statements: ticked managers plus other addresses, one per line.
    def update_contacts
      @organization = Current.organization
      @organization.save_billing_contacts!(user_ids: params[:billing_contact_user_ids],
                                                   emails: params[:billing_contact_emails].to_s.split(/[\s,;]+/))
      redirect_to org_billing_tab_path, notice: "Saved who gets the bills."
    rescue ArgumentError => e
      redirect_to org_billing_tab_path, alert: e.message
    end

    # POST /manage/billing/checkout — start a subscription Checkout Session.
    def checkout
      @organization = Current.organization
      # Upgrading from a section's page opens that one section afterward,
      # not all six (Tim, 2026-12-04; OpenSections).
      section = params[:start_section].to_s
      session[:start_section_after_checkout] = section if OpenSections::SECTIONS.map(&:to_s).include?(section)
      start_checkout(params[:interval])
    end

    # GET /manage/billing/success — Stripe redirects here after checkout. Sync
    # immediately as a fallback in case the webhook hasn't landed yet.
    def success
      @organization = Current.organization
      sync_from_checkout_session(params[:session_id]) if params[:session_id].present?

      # They pressed "Put it on sale" in their first setup and paid: it's on
      # sale now, or it is as soon as Pro has started (FirstSetup).
      setup = FirstSetup.find_by(organization: @organization)
      FirstSetup.pro_started!(@organization) if @organization.reload.on_paid_plan?
      if setup&.sale_requested_at
        return redirect_to(manage_producer_setup_on_sale_path) if setup.reload.on_sale?
        return redirect_to(manage_ticketing_path, notice: "Your payment is still being confirmed. #{setup.production.name} goes on sale as soon as it is.") if setup.unfinished_sale?
      end

      # Producer setup routes through checkout mid-flow — send those users to
      # the manage home (where the what's-next panel is) instead of billing.
      landing = session.delete(:return_to_home_after_checkout) ? manage_path : org_billing_tab_path
      # They upgraded from a section's page: that is the section they want.
      # It opens in full once Pro is on; the others stay as they were.
      if (section = session.delete(:start_section_after_checkout)).present? && @organization.reload.on_paid_plan?
        OpenSections.start!(@organization, section)
        landing = OpenSections.front_path(section)
      end

      if @organization.reload.on_paid_plan?
        redirect_to landing, notice: "You're on CocoScout Pro — thank you!"
      else
        redirect_to landing, notice: "Your subscription is being processed. It'll be active shortly."
      end
    end

    # POST /manage/billing/keep_pro — complimentary Pro is ending and they
    # want to stay. Monthly: Pro carries on on the monthly bill, paid from the
    # card or bank on file (or checkout saves one first); the comp's days are
    # never charged. Yearly: checkout, with the first year starting when the
    # comp ends.
    def keep_pro
      @organization = Current.organization
      return start_checkout("year") if params[:interval] == "year"
      return start_checkout("month") unless payment_method_on_file?

      @organization.start_pro_on_monthly_bill!
      from = @organization.comped? && !@organization.comped_indefinitely? ? @organization.comped_until.next_day.strftime("%B %-d") : "today"
      redirect_to org_billing_tab_path, notice: ProCompEnding.new(@organization).kept_line(from)
    end

    # POST /manage/billing/cancel_pro — end Pro paid on the monthly bill at the
    # end of this month; that month's bill is the last.
    def cancel_pro
      @organization = Current.organization
      unless @organization.pro_on_monthly_bill?
        redirect_to org_billing_tab_path, alert: "There's no monthly Pro plan to cancel." and return
      end

      @organization.cancel_pro_on_monthly_bill!
      redirect_to org_billing_tab_path, notice: "Pro is canceled. It stays on through #{@organization.pro_monthly_until.strftime('%B %-d')}, and that month's bill is the last."
    end

    # POST /manage/billing/portal — open the Stripe-hosted billing portal.
    def portal
      @organization = Current.organization

      if @organization.stripe_customer_id.blank?
        redirect_to org_billing_tab_path, alert: "There's no billing account for this organization yet." and return
      end

      # Remembered so the way back can tell a bank chosen on this visit from
      # one that was already there (existing organizations are left alone).
      session[:billing_method_before_portal] = { "org" => @organization.id,
                                                 "method" => PayoutFundingService.new(@organization).billing_payment_method_id }

      portal_session = Stripe::BillingPortal::Session.create(
        customer: @organization.stripe_customer_id,
        return_url: manage_billing_portal_return_url
      )

      redirect_to portal_session.url, allow_other_host: true
    rescue Stripe::StripeError => e
      Rails.logger.error "Stripe billing portal failed for org #{@organization.id}: #{e.message}"
      redirect_to org_billing_tab_path, alert: "Unable to open the billing portal. Please try again."
    end

    # GET /manage/billing/portal_return — back from the billing portal. A bank
    # account chosen there for bills becomes the payout funding source too
    # (one account, Tim 2026-12-30). Nothing changes when the visit chose
    # nothing new, or chose a card.
    def portal_return
      @organization = Current.organization
      before = session.delete(:billing_method_before_portal)
      notice = nil

      if before && before["org"] == @organization.id
        funding = PayoutFundingService.new(@organization)
        now = funding.billing_payment_method_id
        if now.present? && now != before["method"] && funding.follow_billing!(now)
          notice = "Your payment method is updated. Payout runs are funded from #{@organization.funding_payment_method_label} too."
        end
      end

      redirect_to org_billing_tab_path, notice: notice
    rescue PayoutFundingService::Error => e
      Rails.logger.error "Funding source didn't follow billing for org #{@organization.id}: #{e.message}"
      redirect_to org_billing_tab_path
    end

    private

    # Canonical billing location: the org's "Billing & Plan" tab (index 4).
    def org_billing_tab_path
      section_manage_organization_path(@organization, section: "billing")
    end

    def org_billing_tab_url
      section_manage_organization_url(@organization, section: "billing")
    end

    # A card or bank the monthly bill can be paid from.
    def payment_method_on_file?
      return false if @organization.stripe_customer_id.blank?

      Stripe::Customer.retrieve(@organization.stripe_customer_id).invoice_settings&.default_payment_method.present?
    rescue Stripe::StripeError
      false
    end

    def sync_from_checkout_session(session_id)
      session = Stripe::Checkout::Session.retrieve(session_id)
      return if ProMonthlyStart.from_session!(@organization, session)
      return if session.subscription.blank?
      return unless session.metadata["organization_id"].to_i == @organization.id

      SubscriptionSyncService.from_id(@organization, session.subscription)
    rescue Stripe::StripeError => e
      Rails.logger.error "Failed to sync subscription from session #{session_id}: #{e.message}"
    end
  end
end
