# frozen_string_literal: true

module My
  # Talent-side "My Contracts" — the contracts a signed-in person is on, as
  # the contractor (the Person backing a Contractor: signs, is paid, reports
  # sales) or as one of the people on it (ContractPerson,
  # docs/contract_people_plan.md: the contractor's visibility, nothing to pay
  # or sign), with their terms and, for the contractor, how to get paid.
  class ContractsController < ApplicationController
    include ContractsPage
    include ContractsHome

    before_action :require_authentication
    before_action :set_reportable_contract, only: [ :report_sales, :save_sales_report ]

    def index
      # Every contract of theirs has its card in an organization of theirs:
      # that organization's Contracts is the page (ContractLanding.home_for),
      # so every link that says My Contracts lands there, on any app (Tim,
      # 2026-12-04: installs from before production mode are disregarded).
      # This page is left for a person added to a contract its contractor
      # hasn't placed yet.
      if (home = ContractLanding.home_for(Current.user))
        switch_organization!(home.id)
        flash.keep
        return redirect_to(manage_contracts_with_you_path)
      end

      remember_contracts_home("my")
      load_contracts_page(my_contracts)
    end

    # One contract on a page of its own (Tim, 2026-12-05): its terms, what
    # there is to do, every payment, its dates, and its messages. In their
    # organization's Contracts when the contract has a home there.
    def show
      if (home = ContractLanding.home_for(Current.user))
        switch_organization!(home.id)
        flash.keep
        return redirect_to(manage_contract_with_you_path(params[:id]))
      end

      remember_contracts_home("my")
      load_contracts_page(my_contracts.where(id: params[:id]))
      @contract = @contracts.first
      redirect_to(my_contracts_path, alert: "That contract isn't available.") if @contract.nil?
    end

    # Case 2: the contractor enters ticket sales for each show themselves. We
    # trust the numbers — no manager approval.
    def report_sales
      @shows = reportable_shows
    end

    def save_sales_report
      reported = 0

      ActiveRecord::Base.transaction do
        reportable_shows.each do |show|
          row = sales_params[show.id.to_s]
          next if row.blank?

          count = row[:ticket_count].presence
          revenue = row[:ticket_revenue].presence
          next if count.nil? && revenue.nil?

          financials = show.show_financials || show.build_show_financials
          financials.update!(
            revenue_type: "ticket_sales",
            ticket_count: count.to_i,
            ticket_revenue: revenue.to_f,
            data_confirmed: true,
            contractor_reported_at: Time.current
          )
          # The contractor reports one figure — they sell the tickets, and the
          # org's own ticket sources aren't their business. If the org had
          # already split this show by source, those lines would silently
          # overwrite what was just reported the next time one was touched, so
          # the report replaces them with the single line it represents.
          if financials.ticket_sales_lines.exists?
            financials.ticket_sales_lines.destroy_all
            financials.ticket_sales_lines.create!(tickets_sold: count.to_i, amount: revenue.to_f, position: 0)
          end
          ContractPaymentSyncService.new(show).call
          reported += 1
        end
      end

      redirect_to contract_home,
                  notice: "Thanks — your ticket sales are in. #{@contract.organization.name} will bill you your share."
    end

    private

    def my_contracts
      Contract.visible_to(Current.user)
              # Show real contracts (active/completed/etc.) and e-sign contracts that
              # have actually been sent to them — but not drafts the org is still
              # preparing (unsent / awaiting_send).
              .where("contracts.status != 'draft' OR contracts.signing_state = 'out_for_signature'")
              .includes(:contractor, :production, :organization, :contract_payments,
                        { contract_documents: { file_attachment: :blob } },
                        space_rentals: [ :location, :location_space ])
              .order(created_at: :desc)
    end

    def person_ids
      Current.user.people.select(:id)
    end

    # Only contracts the signed-in person actually holds, and only the Case-2
    # kind they're allowed to report on.
    def set_reportable_contract
      @contract = Contract.joins(:contractor)
                          .where(contractors: { person_id: person_ids })
                          .find_by(id: params[:id])

      if @contract.nil?
        redirect_to contracts_home_path, alert: "That contract isn't available." and return
      end

      unless @contract.contractor_reports_sales?
        redirect_to contracts_home_path, alert: "There's nothing to report on this contract." and return
      end
    end

    def reportable_shows
      @contract.contract_shows.includes(:show_financials).order(:date_and_time).to_a
    end

    def sales_params
      params.fetch(:financials, {}).permit!.to_h
    end
  end
end
