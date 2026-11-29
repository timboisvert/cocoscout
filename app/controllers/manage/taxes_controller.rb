# frozen_string_literal: true

module Manage
  # Money → Taxes: the one place for every tax (Tim, 2026-11-28). The hub
  # itself decides nothing; it gathers what the pages under it know: who
  # needs a 1099 and whose W-9 is missing (Tax::YearRoster), which sales tax
  # returns are due (SalesTaxReturns), and the year's totals for the return
  # (BooksTaxSummary), each with the way into its own page.
  #
  # Pro, by the feature gate; open to anyone the access grid gives Books.
  # People's pay and tax forms show only to the organization's managers, as
  # on the 1099s page itself, and each other part shows to whoever can open
  # the page it leads to.
  class TaxesController < Manage::ManageController
    def index
      org = Current.organization
      @tax_year = (params[:tax_year].presence || Tax::Calendar.working_tax_year).to_i.clamp(2020, Date.current.year + 1)
      @tax_years = ([ Tax::Calendar.working_tax_year, Date.current.year ] + org.tax_form_1099s.distinct.pluck(:tax_year)).uniq.sort.reverse

      @sees_people = Current.user&.superadmin? || org.manageable_by?(Current.user)
      @sees_staffing = @sees_people && org.feature_available?(:staffing)
      @sees_sales_tax = org.feature_available?(:ticketing) && OrganizationAccess.allows?(Current.user, org, :ticketing, :view)
      @sees_books = OrganizationAccess.allows?(Current.user, org, :books, :view) && org.books_categories_set_up_at.present?

      if @sees_people
        @tax_setting = org.tax_setting
        @roster = Tax::YearRoster.new(org, @tax_year)
        @due_date = Tax::Calendar.nec_due_date(@tax_year)
        # The year's forms can be made once the year's last payment is in.
        @year_closed = Date.current > Date.new(@tax_year, 12, 31)
      end

      if @sees_staffing
        staff = org.organization_staff_members.active.includes(:w9_submissions, organization: :tax_setting).to_a
        @staff_w9s = staff.map(&:w9_status).tally
      end

      if @sees_sales_tax
        returns = SalesTaxReturns.new(org, today: Date.current)
        if returns.any_tax?
          @returns_to_file = returns.to_file
          @returns_upcoming = returns.upcoming
          @set_aside_cents = SalesTaxSetAside.cents(org)
        else
          @sees_sales_tax = false
        end
      end

      @summary = BooksTaxSummary.new(org, year: @tax_year) if @sees_books || @sees_sales_tax
    end
  end
end
