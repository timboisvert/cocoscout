# frozen_string_literal: true

module Manage
  # Gates the Production-Company-only management modules. Included once in
  # Manage::ManageController; controllers are mapped to a feature by their
  # controller_path. Producer-plan modules (Shows, Casting, Availability, basic
  # Sign-ups, Messages, Contacts, Documents, Courses) aren't in the map and pass
  # through untouched. Access is decided by the org's plan via
  # Organization#feature_available?.
  module PaidFeatureGate
    extend ActiveSupport::Concern

    # controller_path => Organization::PAID_FEATURES symbol.
    # Staffing is matched by the "manage/staffing" prefix (see #required_paid_feature).
    FEATURE_BY_CONTROLLER = {
      # Money
      "manage/money" => :money,
      "manage/money_financials" => :money,
      "manage/money_payouts" => :money,
      "manage/money_incoming" => :money,
      "manage/money_settings" => :money,
      "manage/show_payouts" => :money,
      "manage/show_financials" => :money,
      "manage/production_expenses" => :money,
      "manage/contracts" => :contracts,
      "manage/contract_settings" => :contracts,
      "manage/contract_templates" => :contracts,
      "manage/contract_signatures" => :contracts,
      "manage/contract_payments" => :contracts,
      "manage/contract_wizard" => :contracts,
      "manage/contract_documents" => :contracts,
      "manage/contract_appendixes" => :contracts,
      "manage/contractors" => :contracts,
      "manage/payout_calculations" => :money,
      "manage/payout_calculation_wizard" => :money,
      "manage/payout_batches" => :money,
      "manage/advances" => :money,
      # Reports
      "manage/reports" => :reports,
      # Casting Table
      "manage/casting_tables" => :casting_table,
      # Performer agreements
      "manage/agreement_templates" => :agreements,
      # Ticketing
      "manage/ticketing" => :ticketing,
      "manage/ticketing_settings" => :ticketing,
      "manage/ticket_listings" => :ticketing,
      "manage/production_ticketings" => :ticketing,
      "manage/ticket_orders" => :ticketing,
      "manage/ticket_comps" => :ticketing,
      "manage/comp_requests" => :ticketing,
      "manage/ticket_balance" => :ticketing,
      "manage/ticket_taxes" => :ticketing,
      "manage/ticket_passes" => :ticketing,
      "manage/ticket_products" => :ticketing,
      "manage/ticket_sales_viewers" => :ticketing,
      "manage/short_links" => :ticketing,
      # Services a show needs (Organization settings → Services)
      "manage/house_services" => :services,
      "manage/books" => :money,
      # Money → Taxes: the hub, and 1099s and W-9s for everyone paid.
      "manage/taxes" => :money,
      "manage/tax1099s" => :money,
      "manage/settlement_days" => :money,
      "manage/ticket_outside_sales" => :money,
      "manage/money_records" => :money,
      "manage/bank_statements" => :money,
      "manage/bills" => :money,
      "manage/invoices" => :money,
      "manage/ticket_gift_certificates" => :ticketing, "manage/ticket_gift_certificate_batches" => :ticketing,
      "manage/donation_thank_yous" => :ticketing,
      "manage/ticket_waitlists" => :ticketing,
      "manage/ticket_group_bookings" => :ticketing,
      "manage/seat_charts" => :ticketing, "manage/ticket_seat_maps" => :ticketing, "manage/ticket_memberships" => :ticketing,
      "manage/ticket_sets" => :ticketing,
      "manage/ticket_donations" => :ticketing, "manage/donation_campaigns" => :ticketing, "manage/donation_letters" => :ticketing,
      # Newsletters: on every plan (Organization::PAID_FEATURES), and here
      # so the section stays its managers' (MANAGER_ONLY_FEATURES).
      "manage/mailing_lists" => :mailing_lists,
      "manage/mailing_list_settings" => :mailing_lists,
      "manage/list_followers" => :mailing_lists,
      "manage/segments" => :mailing_lists,
      "manage/follower_emails" => :mailing_lists,
      "manage/email_packs" => :mailing_lists,
      "manage/followers" => :mailing_lists,
      "manage/signup_pages" => :mailing_lists,
      "manage/follower_uploads" => :mailing_lists,
      "manage/welcome_emails" => :mailing_lists,
      "manage/newsletter_suggestions" => :mailing_lists,
      "manage/newsletter_templates" => :mailing_lists
    }.freeze

    # Pro modules are for the organization's owners and managers (Tim,
    # 2026-10-06: "the Pro tier stuff should be just for managers"). A
    # production-team member (a producer with access to their own production)
    # keeps the free modules. Casting tables are the exception: a production's
    # manager casts their own shows there, under that controller's own rules.
    MANAGER_ONLY_FEATURES = %i[money contracts reports agreements staffing ticketing services mailing_lists].freeze

    # What every Pro plan includes, shown as reinforcement on each upgrade screen.
    # What Pro changes about Newsletters: only the price (Tim, 2026-12-06).
    def self.newsletters_on_pro
      "Newsletters at $#{FollowerEmailBlock::PRO_PRICE_CENTS / 100} per #{ActiveSupport::NumberHelper.number_to_delimited(FollowerEmailBlock::EMAILS)} email credits, with #{FollowerEmailAllowance::INCLUDED_PER_MONTH} per month included"
    end

    PRO_INCLUDES = [
      "Unlimited productions and shows/events",
      "Money: financials, payouts, contracts & advances",
      "Books: all your money in one place, bills, invoices, and statements for your accountant",
      "Ticketing: your own box office, 50¢ per paid ticket",
      "Staffing and Casting Tables",
      "Newsletters at $#{FollowerEmailBlock::PRO_PRICE_CENTS / 100} per #{ActiveSupport::NumberHelper.number_to_delimited(FollowerEmailBlock::EMAILS)} email credits, with #{FollowerEmailAllowance::INCLUDED_PER_MONTH} per month included",
      "Company-wide Reports",
      "Everything in Producer, with no monthly limits"
    ].freeze

    # Rich, sales-oriented copy for each locked module. Shown in the upgrade modal
    # (and as a full-page fallback). Keyed by the PAID_FEATURES symbols.
    #   name        – module name
    #   icon        – shared/module_header_icon key
    #   headline    – punchy benefit-led headline
    #   subhead     – one-sentence value statement
    #   description – short paragraph framing the module
    #   capabilities– [{ title:, body: }] concrete things you can do
    #   outcome     – the "why it matters" payoff line
    FEATURE_DETAILS = {
      ticketing: {
        name: "Ticketing",
        icon: "ticketing",
        headline: "Sell your own tickets, and let the money do the rest",
        subhead: "Your box office page, checkout, and the door, for 50¢ per paid ticket. Ticket money fills in your financials and pays your people.",
        description: "Ticketing is CocoScout as the box office. Set a production up once and every date goes on sale; buyers get QR tickets; your team checks them in on a phone. Each sale lands in your CocoScout balance, fills in the show's financials, and is there to pay performers, staff and contractors on the next payout run.",
        capabilities: [
          { title: "Your own box office", body: "One page for every show you sell, a short link and QR code for posters, and a widget for your own website." },
          { title: "50¢ per paid ticket", body: "Card processing passed through at cost, charged once per order. Buyers pay the fees or you absorb them; free tickets and comps are free." },
          { title: "Work the door with your phone", body: "Scan tickets, find people by name, check whole parties in, sell at the door for cash or card." },
          { title: "Money that does the work", body: "Sales fill in each show's financials, settle revenue shares, and pay your people from the balance, no bank debit to wait on." }
        ],
        outcome: "Sell the tickets, run the door, and pay everyone from the same money, without another platform in the middle."
      },
      money: {
        name: "Money & Payments",
        icon: "dollar-sign",
        headline: "Run the money side of your productions with confidence",
        subhead: "Full production accounting and performer payouts in one connected place, priced fairly: $3/month per performer, only in the months you actually pay them.",
        description: "Money turns show financials, contracts, advances, and payouts into a single system that always ties out — and pays performers straight to their bank. No more spreadsheets, guesswork, or wondering who still needs to get paid. Built by performers and producers who were tired of paying to move their own money.",
        capabilities: [
          { title: "Show & production financials", body: "Record ticket and other revenue per show and watch it roll up by production and time period." },
          { title: "Performer payouts", body: "Set up payout calculations once, work out each performer's split automatically, and pay them straight to their bank in one click." },
          { title: "Fair, per-active pricing", body: "Just $3/month per performer — and only in months you actually pay them. Unlimited payout runs included; a performer you don't pay that month costs nothing." },
          { title: "Contracts & advances", body: "Track third-party contracts and revenue shares, and issue performer advances that recover automatically from future payouts." },
          { title: "Books", body: "Every ticket, class, contract, payout run, bill, and receipt lands on real books by itself. Statements and a tax summary for your accountant, without QuickBooks." }
        ],
        outcome: "Close every show knowing exactly what came in, what went out, and who's been paid — for $3 a performer, only when you pay them."
      },
      contracts: {
        name: "Contracts",
        icon: "clipboard-list",
        headline: "Put every deal in writing — and keep the whole run straight",
        subhead: "Book the dates, agree how the money works, and track what's owed, all in one contract.",
        description: "Contracts hold the agreements behind your shows: who's presenting, which dates they've booked, how ticket revenue or a flat fee is split, and what services you're providing. The events on your calendar and everything you owe or are owed flow from the contract.",
        capabilities: [
          { title: "Book the run", body: "Set up single or recurring dates and review the whole schedule before you commit." },
          { title: "However the deal works", body: "Revenue share, a flat fee, a straight rental, or ticket revenue minus your fee — whoever sells the tickets." },
          { title: "Services", body: "Add technical services and anything else you provide, priced from your own reusable catalog." },
          { title: "Amend as things change", body: "Add or drop dates and payments as the run evolves, without losing the history." }
        ],
        outcome: "Every booking, every dollar, and every change to the deal — in one place both sides can rely on."
      },
      staffing: {
        name: "Staffing",
        icon: "users",
        headline: "Run your team — schedule, manage, and pay them — without the chaos",
        subhead: "Availability, shifts, onboarding, and payments in one workspace, priced fairly: $5/month per staff member, only in the months they actually work.",
        description: "Staffing gives you everything you need to run the people behind the show: who's working, when, what they're owed, and the paperwork to keep it all above board. Built by performers and producers who were tired of paying per head for people who weren't even working that month.",
        capabilities: [
          { title: "Staff availability & work shifts", body: "Collect availability and build shift schedules that fit each event, venue, and role." },
          { title: "Onboarding & org charts", body: "Onboard new staff Gusto-style and map who reports to whom." },
          { title: "Fair, per-active pricing", body: "Just $5/month per staff member — and only in months they're scheduled to work. Nobody working this month? You pay nothing for them." },
          { title: "Pay your staff", body: "Pay staff straight to their bank as often as you like — unlimited payouts are included in the $5." },
          { title: "Tax forms", body: "Generate the tax forms you need — W-9, 1099-NEC, 1096, and more." }
        ],
        outcome: "Keep your team scheduled, paid, and compliant — without leaving CocoScout, and without paying for people who aren't working."
      },
      casting_table: {
        name: "Casting Table",
        icon: "clipboard-list",
        headline: "Cast a whole run of shows at once on one visual board",
        subhead: "See every show and every performer in a single grid, with availability in each cell, and fill it without conflicts.",
        description: "The Casting Table is built for producers juggling many shows at once. Lay out your entire schedule against the people you're casting from, open any cell to pick their roles or acts for that night, and see collisions and gaps before they become problems.",
        capabilities: [
          { title: "One grid, every show", body: "Shows down the side, performers across the top, and who's available in every cell." },
          { title: "Cast from the cell", body: "Open a cell to see that night's whole lineup, who else is on it, and what's still open, then tick a role or act and move on." },
          { title: "Conflict & vacancy detection", body: "Spot double-bookings and unfilled roles instantly, before they cost you." },
          { title: "Finalize & notify", body: "Lock in your cast and notify everyone at once when the board is ready." }
        ],
        outcome: "Cast a season in an afternoon instead of chasing a dozen separate spreadsheets."
      },
      reports: {
        name: "Reports",
        icon: "chart-bar",
        headline: "Understand your whole organization at a glance",
        subhead: "Ticket sales, course sales, revenue, payouts, contracts, and casting, turned into clear reports.",
        description: "Reports gathers the numbers from each part of CocoScout you use into answers you can act on: what's selling, what's making money, what's still owed, and who performs most. Every report prints, or downloads as a spreadsheet.",
        capabilities: [
          { title: "Ticket and course sales", body: "By show, by date, by ticket type, by channel, and by course, with what you keep after fees." },
          { title: "Revenue and payouts", body: "Each production's revenue, day by day or month by month, and what you've paid out and what's still owed." },
          { title: "Contracts", body: "Money in and out of every contract, every payment due, and how often each room is booked." },
          { title: "Shows and casting", body: "Your calendar by kind of event, and who is in the most shows." }
        ],
        outcome: "Make booking, budgeting, and casting decisions from real numbers, not gut feel."
      },
      agreements: {
        name: "Performer Agreements",
        icon: "clipboard-list",
        headline: "Get every performer on the same page — and on the record",
        subhead: "Send agreements, collect e-signatures, and always know who's signed.",
        description: "Performer Agreements turns your code of conduct, payment terms, and policies into a reusable template performers sign online. Send it manually or automatically when someone joins your talent pool, and track it all from one roster.",
        capabilities: [
          { title: "Reusable agreement templates", body: "Write your terms once with merge fields for production, performer, and date, and reuse them across every production." },
          { title: "Online e-signatures", body: "Performers review and sign in-app; each signature is snapshotted with a timestamp for your records." },
          { title: "Manual or automatic sending", body: "Send on your schedule, or have the agreement go out the moment someone is added to a talent pool." },
          { title: "Signed / awaiting / not-sent roster", body: "See at a glance who has signed, who's been sent it, and who still needs it — and resend in a click." }
        ],
        outcome: "Cast with confidence, knowing everyone has agreed to your terms in writing."
      }
    }.freeze

    # NOTE: the before_action is registered explicitly in Manage::ManageController
    # (after set_current_organization) so it runs once the org is loaded.

    private

    # The Pro feature this request requires, or nil if it's a free module.
    def required_paid_feature
      return :staffing if controller_path.start_with?("manage/staffing")

      FEATURE_BY_CONTROLLER[controller_path]
    end

    # Every section opens on every plan (Tim, 2026-11-30: no Pro walls;
    # OpenSections). The plan decides whether the organization can start
    # things in a section, not whether the section opens:
    #
    #   on Pro           the section, as always
    #   not on Pro, GET  what other organizations have with this one there
    #                    (the tickets they sell for it, the followers they
    #                    share), or the section's own page saying what it is
    #                    and what Pro adds
    #   not on Pro, a change or JSON   refused, as before (402)
    #
    # The sections that are the organization's managers' stay theirs on
    # either plan (MANAGER_ONLY_FEATURES).
    def require_paid_feature!
      feature = required_paid_feature
      return if feature.nil?
      return if Current.organization.nil?

      organization = Current.organization
      # Their first show is ready and not on sale yet: Ticketing is the list
      # of what's left to do (FirstSetup), on any plan.
      if controller_path == "manage/ticketing" && (setup = FirstSetup.waiting_to_sell(organization)) && setup.user_id == Current.user&.id
        @setup = setup
        show_manage_sidebar
        return render(template: "manage/producer_setup/waiting_to_sell")
      end

      # Access by module (OrganizationAccess): a bookkeeper, accountant or
      # box office gets the parts their grid gives them.
      theirs = !MANAGER_ONLY_FEATURES.include?(feature) || Current.user&.superadmin? ||
               organization.manageable_by?(Current.user) || OrganizationAccess.governed?(Current.user, organization)
      # Decided by the organization's plan for everyone, superadmins
      # included, so what a plan doesn't have is really not there.
      # Superadmins who need a Pro feature can comp the organization.
      if organization.feature_available?(feature)
        return send_home("That part of CocoScout is for your organization's managers.") unless theirs
        # On Pro a section shows by use (Tim, 2026-12-04): until the
        # organization starts using it, its front page opens as what others
        # have with it, or as what the section is, with the way in. Every
        # other page of the section, and every change, goes through: doing
        # something there is using it.
        return unless section_front?(feature) && !OpenSections.started?(organization, feature)

        return redirect_to(from_others_path(feature)) if from_others_path(feature)

        @open_feature = feature
        @open_copy = OpenSections.copy_for(feature)
        show_manage_sidebar
        return render(template: "manage/open_sections/nothing_yet")
      end

      # It used this section on Pro and isn't on Pro now: its own things
      # are there to read (Tim, 2026-12-04). Reading goes through, under a
      # line that says so; a change, a new thing, or a set-up wizard is
      # sent back with the reason.
      if theirs && !request.format.json? && OpenSections.left_pro?(organization, feature)
        if reading_request?
          @read_only_section = feature
          return
        end

        return redirect_back(fallback_location: OpenSections.front_path(feature),
                             notice: "#{OpenSections.copy_for(feature)[:name]} is read-only until #{organization.name} is on Pro again.")
      end

      respond_to do |format|
        format.json do
          render json: { error: "upgrade_required", feature: feature }, status: :payment_required
        end
        format.html do
          next redirect_to(manage_path, notice: "That part of CocoScout is for your organization's managers.") unless theirs

          # A HEAD is routed like a GET and reads like one.
          reading = request.get? || request.head?
          if reading && (path = from_others_path(feature))
            next redirect_to(path)
          end

          @open_feature = feature
          @open_copy = OpenSections.copy_for(feature)
          # This runs before the callbacks that give a page its side list
          # (the page came up bare on eighteen screens; audit, 2026-12-04).
          show_manage_sidebar
          render template: "manage/open_sections/nothing_yet", status: (reading ? :ok : :payment_required)
        end
        format.any { redirect_to org_billing_tab_path }
      end
    end

    # The page the side list opens for each by-use section.
    SECTION_FRONTS = {
      ticketing: "manage/ticketing#index", mailing_lists: "manage/mailing_lists#index", staffing: "manage/staffing#index",
      money: "manage/money#index", contracts: "manage/contracts#index", reports: "manage/reports#index"
    }.freeze

    # Looking at something, not making or changing it.
    def reading_request?
      (request.get? || request.head?) && !action_name.in?(%w[new edit]) && !controller_path.end_with?("_wizard")
    end

    def section_front?(feature)
      request.get? && request.format.html? && SECTION_FRONTS[feature] == "#{controller_path}##{action_name}"
    end

    # Where a section opens while the organization hasn't started using it
    # (the Producer plan, and Pro before its way in is pressed) and another
    # organization has something with it there (OpenSections.from_others?):
    # a page of its own outside the Pro module, read-only where the thing is
    # theirs.
    def from_others_path(feature)
      # Their own contracts that live nowhere have their card here.
      return manage_contracts_with_you_path if feature == :contracts && ContractLanding.homeless_contract_ids_in(Current.user, Current.organization).any?
      return nil unless OpenSections.from_others?(Current.organization, feature)

      case feature
      when :ticketing then manage_sold_elsewhere_path
      when :mailing_lists then manage_newsletter_followers_path
      when :contracts then manage_contracts_with_you_path
      when :money then manage_contract_income_path
      end
    end

    # Access by module (plan §9.11). Someone whose access is a grid
    # (OrganizationAccess.governed?) gets each module at none, view or
    # manage; this runs after require_paid_feature! so the plan check has
    # already happened. Everyone else keeps the rules above.
    def require_module_access!
      return if Current.organization.nil? || Current.user.nil?
      return unless OrganizationAccess.governed?(Current.user, Current.organization)

      mod = OrganizationAccess.module_for_controller(controller_path)
      return if mod.nil?

      level = if mod == "money"
        OrganizationAccess.money_level(Current.user, Current.organization)
      else
        OrganizationAccess.level(Current.user, Current.organization, mod)
      end
      return if level == "manage"
      return if level == "view" && (request.get? || request.head?)
      # A role is for the organization and a production's team is for one
      # production: where the role stops short, someone on this production's
      # own team keeps what that team gives them (the page's own checks go
      # on to decide, as they do for a team member with no role).
      return if production_team_reaches_here?(mod)
      return if chosen_reviewer_reaches_here?

      notice = if level == "none"
        "That part of CocoScout isn't open to you. One of your organization's managers can give you access."
      else
        "You can look at that but not change it. One of your organization's managers can change it, or give you access."
      end
      respond_to do |format|
        format.json { render json: { error: "forbidden", module: mod, level: level }, status: :forbidden }
        format.any { redirect_to(level == "none" ? manage_path : (request.referer.presence || manage_path), notice: notice) }
      end
    end

    # True on a production's own page in a free section when this person is
    # on that production's team: a manager for anything, a viewer to look.
    def production_team_reaches_here?(mod)
      return false unless OrganizationAccess::FREE_MODULES.include?(mod)

      production_id = controller_path == "manage/productions" ? params[:id] : params[:production_id]
      return false unless production_id.to_s.match?(/\A\d+\z/)

      team_role = Current.user.production_permissions
                         .joins(:production).where(productions: { organization_id: Current.organization.id })
                         .find_by(production_id: production_id)&.role
      team_role == "manager" || (team_role == "viewer" && (request.get? || request.head?))
    end

    # True on an audition's own pages for someone who reviews it
    # (User#reviews_audition?): they read it and cast their vote whatever their role gives
    # Sign-ups. Nothing else is opened here, and the page's own checks
    # (AuditionPage) still decide what they see and keep changes from them.
    def chosen_reviewer_reaches_here?
      return false unless controller_path.start_with?("manage/audition") && params[:id].to_s.match?(/\A\d+\z/)
      return false unless request.get? || request.head? || (controller_path == "manage/audition_people" && action_name == "vote")

      Current.user.reviews_audition?(Current.organization.audition_cycles.find_by(id: params[:id]))
    end

    # Canonical billing location: the org's "Billing & Plan" tab (index 4).
    def org_billing_tab_path
      section_manage_organization_path(Current.organization, section: "billing")
    end

    def event_limit_notice(target_date = nil)
      "You've reached the Producer plan limit of #{Organization::FREE_MONTHLY_EVENT_LIMIT} events " \
        "#{event_limit_month_phrase(target_date)}. Upgrade to Pro for unlimited events."
    end

    # "this month" when the blocked event is in the current calendar month, else
    # the event's own month ("in August" / "in August 2027") — the cap is keyed on
    # the event's scheduled date, not today.
    def event_limit_month_phrase(target_date)
      return "this month" if target_date.nil? || target_date.beginning_of_month == Time.current.beginning_of_month

      format = target_date.year == Time.current.year ? "%B" : "%B %Y"
      "in #{target_date.strftime(format)}"
    end

    # before_action for production-creation actions: redirect Producer-plan orgs
    # that already run their allotted production to billing. The Production model
    # validation is the hard backstop.
    def enforce_free_production_limit
      return if Current.organization.nil?
      return unless Current.organization.at_production_limit?

      respond_to do |format|
        format.json do
          render json: { error: "production_limit_reached", limit: Organization::FREE_PRODUCTION_LIMIT },
                 status: :payment_required
        end
        format.any { redirect_to org_billing_tab_path, notice: production_limit_notice }
      end
    end

    def production_limit_notice
      "The Producer plan includes one production. " \
        "Upgrade to Pro to run unlimited productions."
    end
  end
end
