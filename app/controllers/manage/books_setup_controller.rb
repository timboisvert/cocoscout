# frozen_string_literal: true

module Manage
  # Money → Books → Set up Books (Tim, 2026-11-02; two questions and one
  # button since 1.6): the first thing Books asks for, and the one place to
  # change it later. What kind of organization it is and which of six things
  # are true; the categories come from the answers unless someone opened
  # "Review the categories" and chose by hand. Whether it is a nonprofit is
  # the organization's own answer, never asked here (NonprofitStatus). Until
  # Start Books, every Books page comes here (BooksCategoriesGate). Needs
  # manage on Books; someone who can only look is sent to the books.
  class BooksSetupController < Manage::ManageController
    before_action :require_change!

    def show
      @setup = BooksCategorySetup.new(Current.organization)
      @custom = Current.organization.ledger_accounts.active.where(system: false).order(:name).to_a
    end

    def update
      setup = BooksCategorySetup.new(Current.organization, profile: params[:profile])
      return redirect_to manage_money_books_setup_path, alert: "First, choose what kind of organization this is." unless setup.answered?

      first_time = Current.organization.books_categories_set_up_at.nil?
      # Nobody looked at the lists: they are what the answers recommend.
      offered = first_time && params[:reviewed] != "1" ? setup.categories.select(&:recommended).map(&:id) : params[:offered]
      setup.save!(by: Current.user, offered: offered, custom: custom_params)
      if first_time
        redirect_to manage_money_books_path, notice: "Books is set up. You can change its categories any time in Money settings, under Books."
      else
        redirect_to manage_money_settings_section_path(section: "books"), notice: "Your categories are saved."
      end
    end

    private

    def custom_params
      params.fetch(:custom, {}).permit(income: %i[name description], expense: %i[name description]).to_h
    end

    def require_change!
      return if OrganizationAccess.allows?(Current.user, Current.organization, :books, :manage)

      redirect_to manage_money_books_path, alert: "You can look at the books but not set them up."
    end
  end
end
