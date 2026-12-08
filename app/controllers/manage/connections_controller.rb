# frozen_string_literal: true

module Manage
  # Connections: other organizations' contracts connected to this one as the
  # contractor's own organization (ContractConnections). Each brings that
  # contract's dates into one of this organization's productions, with their
  # ticket sales read-only. Here: where each stands, who in this
  # organization sees the sales, any question left about a date, and Move
  # this contract (My::ContractConnectionsController), for the contractor
  # who runs another organization. A contract is never left unconnected, so
  # nothing here unlinks one.
  # Free, for owners and managers. It is part of Contracts (Tim,
  # 2026-11-30: a connection is a fact about a contract, not a page of its
  # own): each contract's card there opens its own settings (show), and
  # every action comes back to them. The list of all of them (index) stays
  # for a contract that has left this organization, whose kept dates are
  # removed from it.
  class ConnectionsController < Manage::ManageController
    before_action :ensure_org_owner_or_manager
    before_action :set_connection, only: %i[show update remove_dates answer_date pay_to notify]

    def index
      # One card per contract: its latest connection. A contract unlinked and
      # connected again has earlier rows, and each showed as its own card.
      @connections = scope.where.not(status: %w[withdrawn declined placed])
                          .includes(:organization, :linked_production, :requested_by, contract: :production).order(created_at: :desc).to_a
                          .uniq(&:contract_id)
    end

    # One contract's settings: the same card, alone.
    def show
      # Still out for signature: nothing to set until its dates arrive.
      return redirect_to(manage_contracts_with_you_path) if @connection.placed?

      @connections = [ @connection ]
      @single = true
      render :index
    end

    # Who in this organization sees the ticket sales, below its owners and
    # managers: the box office's own three choices.
    def update
      if @connection.update(params.fetch(:connection, {}).permit(:team_manager_sales, :team_viewer_sales, :cast_sales))
        redirect_to manage_connection_path(@connection), notice: "Saved."
      else
        redirect_to manage_connection_path(@connection), alert: @connection.errors.full_messages.to_sentence
      end
    end

    # After a contract has left this organization (moved, or unlinked before
    # contracts stopped being unlinked): remove the coming dates kept from it
    # that nobody is on.
    def remove_dates
      return redirect_to(manage_connection_path(@connection)) unless @connection.status == "unlinked"

      removed, kept = LinkedDates.remove_released!(@connection)
      notice = "#{helpers.pluralize(removed, 'date')} removed from #{@connection.production_name}."
      notice += " #{helpers.pluralize(kept, 'date')} with people on #{kept == 1 ? 'it' : 'them'} stayed: cancel #{kept == 1 ? 'it' : 'them'} yourself, so they're notified." if kept.positive?
      redirect_to manage_connection_path(@connection), notice: notice
    end

    # Who on this side is notified as the contract's tickets sell and comps
    # are given, person by person (LinkedSaleNotices).
    def notify
      chosen = LinkedSaleNotices.choose!(@connection, params[:user_ids], by: Current.user)
      notice = chosen.empty? ? "Saved. Nobody is notified as tickets sell." : "Saved. #{helpers.pluralize(chosen.size, 'person')} will be notified as tickets sell."
      redirect_to manage_connection_path(@connection), notice: notice
    end

    # Where the other organization's payments under the contract are sent:
    # the contractor's bank, or this organization's CocoScout balance. The contractor's own choice
    # (ContractConnections.set_pay_to!).
    def pay_to
      balance = params[:pay_to] == "balance"
      ContractConnections.set_pay_to!(@connection, user: Current.user, balance: balance)
      seller = @connection.organization.name
      notice = if balance
        "Saved. #{helpers.possessive(seller)} payments for this contract will go into #{helpers.possessive(Current.organization.name)} balance. #{seller} has been notified."
      else
        "Saved. #{helpers.possessive(seller)} payments for this contract will go to your bank. #{seller} has been notified."
      end
      redirect_to manage_connection_path(@connection), notice: notice
    rescue ContractConnections::NotAllowed
      redirect_to manage_connection_path(@connection), alert: "Only the contractor on this contract can choose where its payments are sent."
    end

    # A question left open when connecting: is this date of ours the same
    # show as theirs?
    def answer_date
      LinkedDates.resolve!(@connection, contract_show_id: params[:contract_show_id], show_id: params[:show_id], same: params[:same] == "1")
      redirect_to manage_connection_path(@connection), notice: (params[:same] == "1" ? "Treated as the same show. Its cast stays." : "Kept as two events.")
    rescue ArgumentError => e
      redirect_to manage_connection_path(@connection), alert: e.message
    end

    private

    # Only this organization's own: the ones where it is the contractor's side.
    def scope
      ContractConnection.where(linked_organization_id: Current.organization.id)
    end

    def set_connection
      @connection = scope.find(params[:id])
    end
  end
end
