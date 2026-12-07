# frozen_string_literal: true

module Manage
  # Newsletters (V1.1; Tim 2026-10-23; on every plan from its step 3, Tim
  # 2026-12-06): the section's home (lists, segments, emails) and one list's
  # page (its followers, where it collects, and its actions). A list for a contractor is shared with the people on
  # that contractor's contracts (SharedFollowers; Tim, 2026-11-17).
  class MailingListsController < ManageController
    before_action :set_list, only: %i[show update update_words update_productions update_contractor archive unarchive export]

    PER_PAGE = 50

    def index
      @main_list = MailingList.main_for!(Current.organization)
      @lists = Current.organization.mailing_lists.active.main_first.to_a
      @archived_lists = Current.organization.mailing_lists.where.not(archived_at: nil).order(:name).to_a
      @counts = MailingListMembership.joins(:follower).where(mailing_list_id: @lists.map(&:id), followers: { status: "subscribed" })
                                     .group(:mailing_list_id).count
      @collects = MailingListProduction.where(mailing_list_id: @lists.map(&:id)).group(:mailing_list_id).count
      # Following means on a list. A buyer who ticked nothing at checkout
      # still has a follower row (what they bought, for segments) and is on
      # no list, so nothing is ever sent to them: counting those said "143
      # following you in all" over one list of 71 (Tim, 2026-11-13).
      @follower_total = Current.organization.followers.subscribed
                               .where(id: MailingListMembership.where(mailing_list_id: @lists.map(&:id)).select(:follower_id)).count
      @segments = Current.organization.segments.order(:name).to_a
      @drafts = Current.organization.follower_emails.drafts.limit(10).to_a
      @scheduled = Current.organization.follower_emails.scheduled.limit(20).to_a
      @sent = Current.organization.follower_emails.sent_or_sending.limit(20).to_a
      @sales = sales_by_email(@sent)
      @costs = EmailCost.for_emails(Current.organization, @sent)
      @allowance = FollowerEmailAllowance.new(Current.organization)
      # The lists other organizations keep for this one (SharedFollowers):
      # their boxes are on the page the card under Lists opens.
      @shared_lists = SharedFollowers.lists_for_organization(Current.organization).to_a
      # "Worth an email": up to three reasons to write today (step 8).
      @suggestions = NewsletterSuggestions.for(Current.organization)
    end

    def show
      @filter = params[:filter].presence_in(%w[subscribed unsubscribed bounced]) || "subscribed"
      @source = params[:source].presence_in(FollowerSource::KINDS)
      @q = params[:q].to_s.strip
      scope = @list.followers.includes(:person, follower_sources: %i[production added_by_person])
      scope = case @filter
      when "unsubscribed" then scope.where(status: "unsubscribed")
      when "bounced" then scope.where(status: %w[bounced complained])
      else scope.where(status: "subscribed")
      end
      scope = scope.where(id: FollowerSource.where(kind: @source).select(:follower_id)) if @source
      # By name, or by address for the organization's own followers: an
      # address that is partly hidden can't be searched for.
      if @q.present?
        scope = scope.where("followers.name ILIKE :q OR (followers.email ILIKE :q AND followers.id NOT IN (:hidden))",
                            q: "%#{Follower.sanitize_sql_like(@q)}%", hidden: Follower.through_others_only.select(:id))
      end
      @left_out = @list.followers.through_others_only.count
      @order = params[:order] == "oldest" ? "oldest" : "newest"
      scope = scope.order(mailing_list_memberships: { created_at: @order == "oldest" ? :asc : :desc })
      @page = [ params[:page].to_i, 1 ].max
      @total = scope.count
      @followers = scope.offset((@page - 1) * PER_PAGE).limit(PER_PAGE).to_a
      @status_counts = @list.followers.group(:status).count
      @productions = @list.productions.order(:name).to_a
      @all_productions = Current.organization.productions.active.where.not(production_type: "course").order(:name).to_a
      # A list for a contractor: who it can be for, and what that brings.
      unless @list.main? || @list.received?
        @contractors = Current.organization.contractors.order(:name).to_a
      end
      @contract_productions = @list.contract_productions.to_a
    end

    def create
      list = Current.organization.mailing_lists.create(name: params.dig(:mailing_list, :name), kind: "group")
      if list.persisted?
        redirect_to manage_mailing_list_path(list), notice: "#{list.name} is ready. Add people, or pick productions for it to collect from."
      else
        redirect_to manage_mailing_lists_path, alert: "Give the list a name."
      end
    end

    def update
      attrs = params.require(:mailing_list).permit(:name, :checkout_words)
      attrs.delete(:name) if @list.main? # the main list keeps the organization's name
      # A contractor's box: its words are either side's to change, so the
      # change is recorded and the contractor's side notified.
      if @list.for_contractor? && attrs.key?(:checkout_words)
        words = attrs.delete(:checkout_words)
        problem = ContractMailingLists.words_problem(words)
        return redirect_to(manage_mailing_list_path(@list), alert: problem) if problem

        ContractMailingLists.change_words!(@list, words, by: Current.user, organization: Current.organization)
      end
      if @list.update(attrs)
        redirect_to manage_mailing_list_path(@list), notice: "Saved."
      else
        redirect_to manage_mailing_list_path(@list), alert: @list.errors.full_messages.to_sentence
      end
    end

    # The words on a contractor's checkout box, from the "Change text"
    # window (a production's Checkout boxes). Blank, or "Use the usual
    # words", goes back to the usual ones.
    def update_words
      back = url_from(params[:return_to].to_s.start_with?("/") ? "#{request.base_url}#{params[:return_to]}" : nil) || manage_mailing_list_path(@list)
      return redirect_to(back, alert: "Only a contractor's box is changed here.") unless @list.for_contractor?

      words = params[:usual].present? ? "" : params[:words].to_s
      problem = ContractMailingLists.words_problem(words)
      return redirect_to(back, alert: problem) if problem

      before = @list.box_words
      ContractMailingLists.change_words!(@list, words, by: Current.user, organization: Current.organization)
      after = @list.reload.box_words
      redirect_to back, notice: after == before ? "The box still says \"#{after}\"." : "The box now says \"#{after}\". #{@list.contractor_display_name} is notified."
    end

    # Which productions' checkout offers this list's box.
    def update_productions
      return redirect_to(manage_mailing_list_path(@list), alert: "Your main list is on every production's checkout.") if @list.main?

      ids = Current.organization.productions.where(id: Array(params[:production_ids])).pluck(:id)
      MailingList.transaction do
        @list.mailing_list_productions.where.not(production_id: ids).destroy_all
        (ids - @list.mailing_list_productions.pluck(:production_id)).each { |id| @list.mailing_list_productions.create!(production_id: id) }
      end
      redirect_to manage_mailing_list_path(@list), notice: ids.any? ? "Checkout for those productions now offers this list." : "This list doesn't collect at checkout now."
    end

    # Who the list is for: a contractor (it then collects from every
    # production under a live contract with them, and can be shared with
    # the people on those contracts), or nobody in particular.
    def update_contractor
      return redirect_to(manage_mailing_list_path(@list), alert: "Your main list is everyone's.") if @list.main? || @list.received?

      contractor = Current.organization.contractors.find_by(id: params[:contractor_id])
      @list.update!(contractor: contractor, shared_with_contractor: contractor ? params[:shared_with_contractor] != "0" : true)
      SharedFollowersSyncJob.perform_later(@list.id) if @list.shared?
      notice = if contractor.nil? then "This list has no contractor now."
      elsif @list.shared? then "This list is #{contractor.name}'s, and shared with the people on #{contractor.name}'s contracts."
      else "This list is #{contractor.name}'s. It isn't shared."
      end
      redirect_to manage_mailing_list_path(@list), notice: notice
    end

    def archive
      return redirect_to(manage_mailing_list_path(@list), alert: "Your main list can't be archived.") if @list.main?

      @list.update!(archived_at: Time.current)
      redirect_to manage_mailing_lists_path, notice: "#{@list.name} is archived. It stopped collecting; its followers are kept."
    end

    def unarchive
      @list.update!(archived_at: nil)
      redirect_to manage_mailing_list_path(@list), notice: "#{@list.name} is back."
    end

    # A spreadsheet of the list, emailed to the manager (FollowersExportJob).
    def export
      person = Current.user.person
      return redirect_to(manage_mailing_list_path(@list), alert: "Your account needs a profile to get the spreadsheet.") unless person

      FollowersExportJob.perform_later(person.id, list_id: @list.id)
      redirect_to manage_mailing_list_path(@list), notice: "We're making the spreadsheet. It'll be in your email in a minute."
    end

    # From a person's page in Contacts: add them to a list.
    def add_person
      person = Current.organization.people.find(params[:person_id])
      list = Current.organization.mailing_lists.active.find(params[:mailing_list_id])
      unless params[:permission] == "1"
        return redirect_back(fallback_location: manage_mailing_list_path(list), alert: "Confirm #{person.name} signed up to hear from you before adding them.")
      end

      follower = Follower.for!(Current.organization, person.email, name: person.name)
      if follower.subscribed? || follower.status == "unsubscribed"
        list.mailing_list_memberships.find_or_create_by!(follower: follower)
        follower.follower_sources.create!(kind: "contacts", mailing_list: list, occurred_at: Time.current,
                                          added_by_person: Current.user.person)
      end
      notice = follower.subscribed? ? "#{person.name} is on #{list.name}." : "#{person.name} unsubscribed from your emails, so they won't get them."
      redirect_back fallback_location: manage_mailing_list_path(list), notice: notice
    end

    private

    def set_list
      @list = Current.organization.mailing_lists.find(params[:id])
    end

    # Tickets and money each sent email brought in, by its campaign.
    def sales_by_email(emails)
      FollowerEmailSales.for(Current.organization, emails)
    end
  end
end
