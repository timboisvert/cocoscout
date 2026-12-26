# frozen_string_literal: true

module Manage
  # Money → Books → Funds (1.6, Nonprofits): what each fund holds, the two
  # totals a nonprofit's statements need, and a window to add or change a
  # fund. Only a nonprofit has the page (NonprofitStatus). Books access, by
  # the grid; changing needs manage.
  class FundsController < Manage::ManageController
    include BooksCategoriesGate

    before_action :require_nonprofit
    before_action :require_change!, only: %i[create update destroy]
    before_action :set_fund, only: %i[update destroy]

    def index
      @balances = FundBalances.new(Current.organization)
    end

    def create
      fund = Current.organization.funds.new(fund_params)
      if fund.save
        redirect_to manage_money_funds_path, notice: "#{fund.name} is a fund. Money you record can be given to it and spent from it."
      else
        redirect_to manage_money_funds_path, alert: "#{fund.errors.full_messages.to_sentence}. Nothing was saved."
      end
    end

    def update
      if @fund.update(fund_params)
        redirect_to manage_money_funds_path, notice: "#{@fund.name} was saved."
      else
        redirect_to manage_money_funds_path, alert: "#{@fund.errors.full_messages.to_sentence}. Nothing was saved."
      end
    end

    # A fund nothing names is removed. One with money in its history is put
    # away instead, and only once it holds nothing.
    def destroy
      if !@fund.used?
        @fund.destroy!
        redirect_to manage_money_funds_path, notice: "#{@fund.name} was removed."
      elsif FundBalances.new(Current.organization).balance_of(@fund).zero?
        @fund.update!(archived_at: Time.current)
        redirect_to manage_money_funds_path, notice: "#{@fund.name} was put away. Its history stays in Books."
      else
        redirect_to manage_money_funds_path, alert: "#{@fund.name} still holds money. Spend it, or record it moving out, before putting the fund away."
      end
    end

    private

    def require_nonprofit
      return if Current.organization.nonprofit_status.nonprofit?

      redirect_to manage_money_books_path, alert: "Funds are for a nonprofit. Organization settings, under Nonprofit, is where that is answered."
    end

    def require_change!
      return if OrganizationAccess.allows?(Current.user, Current.organization, :books, :manage)

      redirect_to manage_money_funds_path, alert: "You can look at the books but not change them."
    end

    def set_fund
      @fund = Current.organization.funds.find(params[:id])
    end

    def fund_params
      params.require(:fund).permit(:name, :description, :kind, :spend_by)
    end
  end
end
