# frozen_string_literal: true

module Manage
  # An organization's Newsletters page for what other organizations collect
  # for it (Newsletters, step 1; Tim, 2026-12-06): each organization that
  # sells its tickets under a contract offers its mailing list at checkout
  # (ContractMailingLists), and the buyers who tick the box follow it
  # (SharedFollowers). Here it sees each seller's box as buyers see it,
  # changes the words, switches its side off or on, and reads who follows.
  # Nothing is downloaded: these followers are for use on CocoScout.
  #
  # It is what the section opens as until the organization emails followers
  # itself (PaidFeatureGate sends a free organization here when a connection
  # has brought a list), so it sits outside the Pro module on purpose.
  # For owners and managers.
  class SharedFollowersController < Manage::ManageController
    before_action :ensure_org_owner_or_manager
    before_action :set_list, only: %i[update_words offer]

    def index
      @lists = SharedFollowers.lists_for_organization(Current.organization).to_a
      # People who followed from its ticket page are listed here too (TicketPageFollow).
      @from_page = SharedFollowers.page_followers?(Current.organization)
      return redirect_to(manage_path) if @lists.empty? && !@from_page

      # Inside the full section, or the section's own page until it is started.
      @started = OpenSections.started?(Current.organization, :mailing_lists)
      @q = params[:q].to_s.strip
      @followers = SharedFollowers.all_rows(Current.organization, @lists, q: @q)
      @total = @q.present? ? SharedFollowers.all_rows(Current.organization, @lists).size : @followers.size
      @counts = @lists.to_h { |list| [ list.id, SharedFollowers.count(list) ] }
      @lately = @lists.to_h { |list| [ list.id, SharedFollowers.joined_lately(list) ] }
    end

    # The old spreadsheet address: it no longer answers with one.
    def download
      redirect_to manage_shared_followers_path, alert: SharedFollowers::NO_DOWNLOAD
    end

    # The words on this organization's box at a seller's checkout. Blank, or
    # "Use the usual words", goes back to the usual ones. The seller is
    # notified.
    def update_words
      words = params[:usual].present? ? "" : params[:words].to_s
      problem = ContractMailingLists.words_problem(words)
      return redirect_to(manage_shared_followers_path, alert: problem) if problem

      before = @list.box_words
      ContractMailingLists.change_words!(@list, words, by: Current.user, organization: Current.organization)
      after = @list.reload.box_words
      seller = @list.organization.name
      redirect_to manage_shared_followers_path,
                  notice: after == before ? "The box still says \"#{after}\"." : "The box now says \"#{after}\". #{seller} is notified."
    end

    # This organization's own switch for one seller. Off takes its box off
    # that seller's checkout and removes nobody; the seller is notified.
    def offer
      on = params[:offered] == "1"
      ContractMailingLists.set_contractor_offers!(@list, on)
      seller = @list.organization.name
      redirect_to manage_shared_followers_path,
                  notice: on ? "Your mailing list is switched on for #{seller}. #{seller} is notified." :
                               "Your mailing list is switched off for #{seller}, so its checkout no longer shows your box. Nobody was taken off your list, and #{seller} is notified."
    end

    private

    def set_list
      @list = SharedFollowers.lists_for_organization(Current.organization).find_by(id: params[:id])
      redirect_to(manage_shared_followers_path, alert: "That list isn't shared with #{Current.organization.name}.") unless @list
    end
  end
end
