# frozen_string_literal: true

module Manage
  # Money → Books → Statements (plan E1 and E2): profit and loss, the
  # balance sheet and cash flow, each on the page, printable, as a PDF
  # and as a CSV; the whole ledger as a CSV; and the lock that closes the
  # books through a date. Books access, by the grid; locking needs manage,
  # unlocking the owner.
  class BooksStatementsController < Manage::ManageController
    include BooksCategoriesGate
    KINDS = %w[pnl balance cash].freeze
    # A nonprofit's also: its spending by what it was for (FunctionalExpenses).
    FUNCTIONAL = "functional"
    # The nonprofit's own year, when it isn't the calendar's.
    OWN_YEAR = "own_year"

    before_action :require_change!, only: %i[lock unlock functions]

    def show
      @status = Current.organization.nonprofit_status
      @kind = params[:kind].presence_in(KINDS + (@status.nonprofit? ? [ FUNCTIONAL ] : [])) || "pnl"
      @own_year = (@status.year_containing(Date.current) unless @status.calendar_year?)
      @period = params[:period].presence_in(BooksReport::PERIODS.keys - [ "all_time" ] + (@own_year ? [ OWN_YEAR ] : []))
      # Functional expenses are read for a year: the organization's own, or the calendar's.
      @period ||= @kind == FUNCTIONAL ? (@own_year ? OWN_YEAR : "this_year") : "this_month"
      @range = @period == OWN_YEAR ? (@own_year.begin.beginning_of_day..@own_year.end.end_of_day) : BooksReport.period_range(@period)
      @as_of = (Date.parse(params[:as_of]) rescue nil) || Date.current
      @by_production = params[:by_production] == "1"
      @statements = BooksStatements.new(Current.organization, basis: params[:basis])
      @statement = case @kind
      when "balance" then @statements.balance_sheet(@as_of)
      when "cash" then @statements.cash_flow(@range)
      when FUNCTIONAL then @statements.functional_expenses(@range)
      else @statements.profit_and_loss(@range, by_production: @by_production)
      end
      @words = @statements.words
      @downloads = Current.organization.books_downloads.recent.with_attached_file.limit(8).to_a

      respond_to do |format|
        format.html { render layout: "print" if params[:print] == "1" }
        format.pdf { send_data BooksStatementPdf.new(Current.organization, @statement).render, filename: "#{@statement.title.parameterize}-#{@statement.subtitle.parameterize}.pdf", type: "application/pdf", disposition: "inline" }
        format.csv { send_data @statements.to_csv(@statement), filename: "#{@statement.title.parameterize}-#{@statement.subtitle.parameterize}.csv", type: "text/csv" }
      end
    end

    # The whole ledger as a spreadsheet: asked for here, put together in the
    # background (BooksDownload), and listed on this page when it's ready.
    # A GET, so someone who can only look at Books (an accountant) can ask.
    def ledger
      BooksDownload.ask!(organization: Current.organization, by: Current.user, kind: "ledger")
      redirect_to manage_money_statements_path(anchor: "downloads"), notice: "The whole ledger: #{BooksDownload::ASKED}"
    end

    # Lock the books through the last day of a month.
    def lock
      through = (Date.parse(params[:through]) rescue nil)&.end_of_month
      return redirect_to manage_money_statements_path, alert: "Pick the month to lock through." unless through
      return redirect_to manage_money_statements_path, alert: "That month is not over yet." if through >= Date.current

      Current.organization.update!(books_locked_through: through, books_locked_at: Time.current, books_locked_by: Current.user)
      redirect_to manage_money_statements_path, notice: "Locked. Nothing can be dated #{through.strftime('%B %-d, %Y')} or earlier; a change the engine has to make lands on #{(through + 1).strftime('%b %-d')} instead."
    end

    def unlock
      return redirect_to manage_money_statements_path, alert: "Only the owner can unlock the books." unless Current.organization.owned_by?(Current.user) || Current.user.superadmin?

      Current.organization.update!(books_locked_through: nil, books_locked_at: nil, books_locked_by: nil)
      redirect_to manage_money_statements_path, notice: "Unlocked. Lock them again when you are done."
    end

    # Each spending category's function, set once (FunctionalExpenses).
    def functions
      accounts = FunctionalExpenses.categories(Current.organization).index_by { |account| account.id.to_s }
      LedgerAccount.transaction do
        params.fetch(:functions, {}).each do |id, shares|
          account = accounts[id.to_s] or next
          next if shares.values_at(:program, :management, :fundraising).all?(&:blank?)

          FunctionalExpenses.set!(account, program: shares[:program], management: shares[:management], fundraising: shares[:fundraising])
        end
      end
      redirect_to manage_money_statements_path(kind: FUNCTIONAL, period: params[:period].presence), notice: "Saved. The statement is worked out again with these shares."
    rescue FunctionalExpenses::Error => e
      redirect_to manage_money_statements_path(kind: FUNCTIONAL, period: params[:period].presence), alert: e.message
    end

    private

    def require_change!
      return if OrganizationAccess.allows?(Current.user, Current.organization, :books, :manage)

      redirect_to manage_money_statements_path, alert: "You can look at the statements but not lock the books."
    end
  end
end
