# frozen_string_literal: true

module My
  class ProductionsController < ApplicationController
    def index
      @person = Current.user.person
      @people = Current.user.people.active.order(:created_at).to_a
      people_ids = @people.map(&:id)

      # Get all productions where user (via any profile) is in the talent pool
      pairs = CastFrom.pairs(person_ids: people_ids)

      @productions = Production.where(id: pairs.map(&:first).uniq)
                               .includes(:organization)
                               .order(:name)
                               .to_a

      # Which of their profiles each production casts from
      @production_entities = @productions.to_h do |production|
        [ production.id, @people.select { |person| pairs.include?([ production.id, person.id ]) }.map { |person| { type: "person", entity: person } } ]
      end
    end

    def show
      @person = Current.user.person
      @people = Current.user.people.active.order(:created_at).to_a
      people_ids = @people.map(&:id)

      @production = Production.find(params[:id])

      # Which of their profiles the production casts from
      cast_from = CastFrom.pairs(production_ids: [ @production.id ], person_ids: people_ids).map(&:last)
      @cast_from_people = @people.select { |person| cast_from.include?(person.id) }

      unless @cast_from_people.any?
        redirect_to my_productions_path, alert: "You're not in the talent pool for this production."
        return
      end

      # Get upcoming shows for this production where user is assigned
      @upcoming_assignments = ShowPersonRoleAssignment
        .joins(:show)
        .where(shows: { production_id: @production.id })
        .where("shows.date_and_time >= ?", Time.current)
        .where(assignable_type: "Person", assignable_id: people_ids)
        .includes(:show, :role)
        .order("shows.date_and_time ASC")
        .to_a

      # Build calendar data for all shows in this production
      # Load shows from 6 months ago to 12 months in the future
      start_date = 6.months.ago.beginning_of_month
      end_date = 12.months.from_now.end_of_month

      @calendar_shows = @production.shows
        .where("date_and_time >= ? AND date_and_time <= ?", start_date, end_date)
        .where(canceled: false)
        .includes(:location, :event_linkage)
        .order(:date_and_time)
        .to_a

      # Build assignment lookup for highlighting user's assignments
      all_assignments = ShowPersonRoleAssignment
        .where(show_id: @calendar_shows.map(&:id))
        .where(assignable_type: "Person", assignable_id: people_ids)
        .includes(:role)
        .to_a

      @calendar_assignments_by_show = all_assignments.group_by(&:show_id)

      # Group shows by month for the calendar view
      @calendar_shows_by_month = @calendar_shows.group_by { |show| show.date_and_time.beginning_of_month }

      # The Tickets card: the production's link, for sharing (TicketSalesAccess),
      # and the discount codes shared with them.
      @ticket_link_url = production_ticket_link_url(@production)
      if @ticket_link_url
        team = TicketSalesAccess.team_level_for(Current.user, @production).present? || @production.organization.manageable_by?(Current.user)
        @ticket_codes = TicketDiscountCode.shared_for_production(@production, cast: !team)
      end

      # Load messages for this production (where production is a regardable)
      production_message_ids = MessageRegard.where(regardable: @production).pluck(:message_id)
      @production_messages = Message.where(id: production_message_ids)
                                    .where(parent_message_id: nil)  # Only root messages
                                    .includes(:sender, :recipient, :message_regards, :child_messages, images_attachments: :blob)
                                    .order(created_at: :desc)
                                    .limit(20)

      # For the send message modal
      @email_draft = EmailDraft.new
    end

    def leave
      @production = Production.find(params[:id])

      # Out of its own pool, and left out of it in any pool it uses: the other
      # productions that use those pools can still cast them.
      ProductionLeftOut.transaction do
        @production.casts_from_profiles(Current.user).each do |person|
          @production.talent_pool.talent_pool_memberships.where(member: person).destroy_all
          next unless @production.casts_from?([ person.id ])

          @production.production_left_outs.create_or_find_by!(person: person).update!(left_themselves: true)
        end
      end

      # Notify producers with notifications enabled
      notify_producers_of_departure

      redirect_to my_productions_path, notice: "You've been removed from #{@production.name}'s talent pool."
    end

    def agreement
      @person = Current.user.person
      return redirect_to my_dashboard_path, alert: "No profile found." unless @person

      @production = Production.find(params[:id])

      # Verify user is in talent pool
      unless @person.in_talent_pool_for?(@production)
        redirect_to my_productions_path, alert: "You're not in the talent pool for this production."
        return
      end

      @signature = @production.agreement_signature_for(@person)
      @agreement_content = @production.rendered_agreement_content(@person)
    end

    def sign_agreement
      @person = Current.user.person
      return redirect_to my_dashboard_path, alert: "No profile found." unless @person

      @production = Production.find(params[:id])

      # Verify user is in talent pool
      unless @person.in_talent_pool_for?(@production)
        redirect_to my_productions_path, alert: "You're not in the talent pool for this production."
        return
      end

      # Check if already signed
      if @production.agreement_signed_by?(@person)
        redirect_to my_production_agreement_path(@production), notice: "You've already signed this agreement."
        return
      end

      # Check if agreement exists
      unless @production.agreement_template.present?
        redirect_to my_production_path(@production), alert: "No agreement is required for this production."
        return
      end

      # Create the signature
      AgreementSignature.sign!(
        person: @person,
        production: @production,
        request: request
      )

      redirect_to my_production_agreement_path(@production), notice: "Thank you for signing the agreement!"
    end

    private

    # The production's ticket link for someone on it (Tim, 2026-10-16): its
    # production team, or everyone in its talent pool when Who sees sales
    # says so. Only with Pro, the box office open, and dates on sale; each
    # show's page carries that date's own link and count.
    def production_ticket_link_url(production)
      org = production.organization
      profile = org.ticketing_profile
      return nil unless org.feature_available?(:ticketing) && profile&.enabled?
      return nil unless production.ticket_listings.where.not(status: %w[draft canceled]).exists?

      level = TicketSalesAccess.team_level_for(Current.user, production)
      level ||= :numbers if org.manageable_by?(Current.user) || profile.cast_sales == "production_cast"
      return nil unless level

      short_link_url(code: ShortLink.canonical_for!(production).code)
    end

    def notify_producers_of_departure
      # Get all users with notifications enabled for this production
      notifiable_users = ProductionNotificationSetting.users_to_notify(@production)

      notifiable_users.each do |user|
        next unless user.person.present?

        # Build the message
        talent_pool_url = Rails.application.routes.url_helpers.manage_casting_talent_pool_url(
          @production,
          **Rails.application.config.action_mailer.default_url_options
        )
        rendered = ContentTemplateService.render("talent_left_production", {
          recipient_name: user.person&.first_name || "there",
          talent_name: Current.user.person&.name.presence || "A talent",
          production_name: @production.name,
          groups_removed: "the production",
          talent_pool_url: talent_pool_url
        })

        MessageService.send_direct(
          template_key: "talent_left_production", push_body: rendered[:push_body],
          sender: nil,
          recipient_person: user.person,
          subject: rendered[:subject],
          body: rendered[:body],
          production: @production,
          organization: @production.organization
        )
      end
    end
  end
end
