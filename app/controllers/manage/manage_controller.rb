# frozen_string_literal: true

module Manage
  # Under ApplicationController since V1.1 (it was ActionController::Base):
  # Manage gets activity tracking and the app's layout (resolve_layout), now
  # that production mode opens inside the app for generation-2 builds.
  class ManageController < ApplicationController
    include ShowsWhatsNew
    include Manage::PaidFeatureGate
    include HomeHelper
    include Manage::WeekLoaders
    include OrganizationContext

    # My's own trackers; Manage keeps its own (track_last_dashboard,
    # show_manage_sidebar).
    skip_before_action :track_my_dashboard
    skip_before_action :show_my_sidebar

    # before_action :hide_sidebar
    before_action :set_current_organization, if: -> { Current.user.present? }
    before_action :set_current_production, if: -> { Current.user.present? }
    # NOTE: no `except:` here. `except:` matches by action name across ALL
    # subclasses, so exempting :index would (wrongly) let every manage controller's
    # index run with no organization and blow up on Current.organization.*. The
    # dashboard's own index/welcome self-handle a missing org — that's exempted
    # inside the method by checking for the base controller specifically.
    before_action :require_current_organization, if: lambda {
      Current.user.present?
    }
    before_action :ensure_user_has_access_to_company, if: lambda {
      Current.user.present? && Current.organization.present?
    }, except: %i[index]
    before_action :ensure_user_has_access_to_production, if: -> { Current.user.present? },
                  except: %i[index]
    # Pro-tier gate — runs after the org is loaded and access is confirmed.
    before_action :require_paid_feature!, if: -> { Current.user.present? }
    before_action :require_module_access!

    before_action :note_mode_switch
    # A show canceled, taken away or moved by this request: the next page
    # offers to notify the cast and staff (ShowChanges; docs/show_change_notices_plan.md).
    after_action :offer_tell_people
    before_action :track_last_dashboard
    before_action :show_manage_sidebar

    def index
      # Home is a page. A fetch that asked for JSON and was sent here (by a
      # redirect it followed) gets a 406, not a 500 from a JSON Home that
      # doesn't exist (Sentry 4963fb53, 2026-12-13).
      return head(:not_acceptable) if request.format.json?

      # Explicitly ensure cookie is set before any redirect
      track_last_dashboard

      # Redirect to organization selection if no organization is set
      unless Current.organization
        # Clear any stale intent — user navigated to /manage generically
        session.delete(:manage_onboarding_intent)
        redirect_to select_organization_path and return
      end

      # Build org-level home page data (filtered by user access). Preload what
      # the dashboard payloads and production cards read per production, so a
      # page of productions doesn't query each one individually.
      @productions = Current.user.accessible_productions.order(:name).includes(
        { audition_cycles: :audition_requests },
        { posters: { image_attachment: :blob } }
      )
      @production_dashboards = DashboardService.generate_all(@productions)

      # What the dashboards say across every production: the open audition
      # calls, the live sign-up forms (soonest next event first), for the status bar.
      @all_open_calls, @all_sign_up_forms = [], []
      @productions.each do |production|
        dashboard = @production_dashboards[production.id] or next
        dashboard[:open_calls][:with_auditionees].each { |c| @all_open_calls << c.merge(production: production) }
        dashboard[:sign_up_forms].each { |f| @all_sign_up_forms << f.merge(production: production) }
      end
      # Sign-ups this user hasn't voted on, the number the Sign-ups page's
      # To review box shows (AuditionsToReview, Tim 2026-11-20).
      @total_audition_signups = AuditionsToReview.new(user: Current.user, productions: @productions).total
      @all_sign_up_forms.sort_by! { |f| f[:instance]&.show&.date_and_time || 100.years.from_now }

      # The week, show by show (Design B, Tim 2026-10-27): seven days from
      # the week's Sunday, or three days from the day asked for (?days=3,
      # remembered). A phone works one day at a time (?day=).
      @home_days = params[:days].present? ? (params[:days].to_s == "3" ? 3 : 7) : (session[:home_days] == "3" ? 3 : 7)
      session[:home_days] = @home_days.to_s if params[:days].present?
      requested_day = parse_day(params[:day])
      if @home_days == 3
        @selected_day = requested_day || Date.current
        @range = (@selected_day..(@selected_day + 2))
        @week_start = @selected_day.beginning_of_week
      else
        @week_start = requested_day ? requested_day.beginning_of_week : parse_week_start(params[:week_start])
        @range = (@week_start..(@week_start + 6))
      end
      @week_end = @week_start + 6
      shows = shows_in_range(@range, productions: @productions, canceled: true)
      @selected_day ||= requested_day ||
        (@range.cover?(Date.current) ? Date.current : nil) ||
        shows.first&.date_and_time&.to_date || @range.first
      pro_manager = Current.organization.on_paid_plan? && (Current.user.superadmin? || Current.organization.manageable_by?(Current.user))
      @home = HomeWeek.new(organization: Current.organization, user: Current.user, days: @range.to_a,
                           shows: shows, show_cast: build_show_cast(shows), pro_manager: pro_manager,
                           productions: @productions)
      @calendar_months = calendar_months_around(@week_start)
      @show_dates = calendar_show_dates(@calendar_months.first.beginning_of_week, @calendar_months.last.end_of_month.end_of_week, productions: @productions)
      # A day of auditions is a day with something on it, in the pickers too.
      @show_dates |= AuditionSession.joins(:audition_cycle)
                                    .where(audition_cycles: { production_id: @productions.map(&:id) })
                                    .where(start_at: @calendar_months.first.beginning_of_week.beginning_of_day..@calendar_months.last.end_of_month.end_of_week.end_of_day)
                                    .pluck(:start_at).map { |t| t.in_time_zone.to_date }.to_set
      @week_statuses = @home.staffing_on? ? calendar_week_statuses(@calendar_months.first.beginning_of_week, @calendar_months.last.end_of_month.end_of_week) : {}


      # The money and hours waiting, for the managers who handle them on Pro.
      if pro_manager
        todo = MoneyTodoService.new(user: Current.user, organization: Current.organization, row_limit: 0)
        # Only what can be paid now: money already in a run, or for a show
        # that hasn't happened, isn't anything to do (Tim, 2026-11-02).
        payable = todo.payouts.amounts[:to_pay].to_f
        @home_attention = { days: todo.settle_days.count.to_i, oldest_day: todo.settle_dates.first&.iso8601, payouts: payable > 0.004 ? 1 : 0, payouts_amount: payable,
                            hours: Current.organization.staff_time_entries.pending.distinct.count(:person_id),
                            # Past due, both ways: the same figures as the panels on Money.
                            bills_overdue: todo.bills.overdue_count.to_i, bills_overdue_amount: todo.bills.overdue_amount,
                            incoming_overdue: todo.incoming.overdue_count.to_i, incoming_overdue_amount: todo.incoming.overdue_amount }
      end
      @home_status = home_status_items(pro_manager)
      @setup_to_finish = FirstSetup.to_remind(Current.user, Current.organization)

      set_whats_new("production_teams")
      render "home"
    end

    # Home's Actions box: one line per thing waiting, only when it has
    # something in it. Each is { key:, topic:, tone:, text:, detail:,
    # action: { path: | modal: } }; the whole line is the link. Topics
    # group the lines; within a topic the red ones (someone's missing)
    # come first. ?all_actions=1 (a superadmin, or development) adds an
    # example of every kind, to see them all at once (Tim, 2026-10-28).
    TOPIC_ORDER = %w[Casting Sign-ups Staffing Ticketing Money Contracts].freeze
    TONE_ORDER = { red: 0, amber: 1, pink: 2, gray: 3 }.freeze

    def home_status_items(pro_manager)
      items = []
      # What a nonprofit has due (1.6; NonprofitHome): first, as drawn.
      @nonprofit_home = NonprofitHome.new(Current.organization)
      items.concat(@nonprofit_home.actions(donations: OrganizationAccess.allows?(Current.user, Current.organization, :donations, :view),
                                           certificate: Current.user.superadmin? || Current.organization.manageable_by?(Current.user)))
      # Casting's lines are the ones Casting's own page shows, date by
      # date and by the same rule (CastingFrontPage): someone to replace,
      # a cast to notify. Each opens what its line on Casting opens (Tim,
      # 2026-12-29: Home said a notified cast hadn't been, sent him to
      # Casting, and left out a replacement Casting listed).
      urgent = CastingFrontPage.new(Current.user.accessible_productions.castable).rows.select { |row| row.state.in?(%i[replace notify]) }
                               .sort_by { |row| [ row.state == :replace ? 0 : 1, row.show.date_and_time ] }
      urgent.first(3).each do |row|
        its = row.show.production
        where = "#{its.name}, #{row.show.date_and_time.strftime('%A, %B %-d')}"
        if row.state == :replace
          who = row.outs.map { |person, _part| person.name }.uniq
          items << { key: "replace-#{row.show.id}", topic: "Casting", tone: :red, text: who.any? ? "#{who.to_sentence} can’t make it" : "Someone is needed",
                     detail: where, action: { path: manage_casting_vacancy_path(its, row.vacancy) } }
        else
          items << { key: "notify-#{row.show.id}", topic: "Casting", tone: :amber,
                     text: row.waiting.positive? ? "#{helpers.pluralize(row.waiting, 'person')} cast and not notified" : "The cast has not been notified",
                     detail: where, action: { path: manage_casting_show_cast_path(its, row.show) } }
        end
      end
      if (more = urgent.size - 3).positive?
        items << { key: "casting-more", topic: "Casting", tone: :amber, text: "#{helpers.pluralize(more, 'more date')} to replace someone on or notify", action: { path: manage_casting_path } }
      end
      # A date change with something CocoScout couldn't finish (a refund that
      # failed, someone to tell directly), or one still going: its page has
      # what to do. It drops off once nothing is left (Tim, 2026-11-27).
      Current.organization.date_changes.applied
             .where("status = 'applying' OR problems @> ?", [ { status: "open" } ].to_json)
             .includes(:production).order(:created_at).last(5).each do |change|
        next unless change.production && Current.user.manager_for_production?(change.production)

        left = change.open_problems.size
        did = { "cancel" => "Canceling", "move" => "Moving", "restore" => "Bringing back" }[change.kind]
        done = { "cancel" => "canceled", "move" => "moved", "restore" => "brought back" }[change.kind]
        items << { key: "date-change-#{change.id}", topic: "Shows", tone: :amber,
                   text: left.zero? ? "#{did} #{change.production.name}'s dates is still going" : "#{change.production.name}'s dates were #{done}: #{left} #{left == 1 ? 'thing' : 'things'} left to sort out",
                   action: { path: manage_date_change_path(change) } }
      end
      if @total_audition_signups.positive?
        items << { key: "signups", topic: "Sign-ups", tone: :pink, text: "#{@total_audition_signups} #{'audition request'.pluralize(@total_audition_signups)} to review",
                   action: { path: manage_signups_path } }
      end
      if @home.staffing_on?
        words = []
        words << "Staffing is a draft" if @home.staffing_draft?
        d = @home.declined_this_range.size
        words << "#{d} can't make it" if d.positive?
        words << "#{@home.open_slots} open #{'slot'.pluralize(@home.open_slots)}" if words.empty? && @home.open_slots.positive?
        if words.any?
          items << { key: "staffing", topic: "Staffing", tone: d.positive? ? :red : :amber, text: words.join(" · "),
                     action: { path: manage_staffing_scheduling_path(week_start: @week_start.to_s) } }
        end
      end
      if @home_attention && @home_attention[:hours].positive?
        items << { key: "hours", topic: "Staffing", tone: :gray, text: hours_to_approve_words(@home_attention[:hours]),
                   action: { path: manage_staffing_timesheets_path } }
      end
      if @home.tickets_on?
        # Not the two that nag rather than ask (Tim, 2026-10-28): the box
        # office not open yet, and drafts not on sale yet.
        alerts = TicketingDashboard.new(Current.organization).alerts.reject { |a| a.eyebrow.in?([ "Not open yet", "Not on sale yet" ]) }
        alerts.each_with_index do |alert, i|
          first = alert.actions.first
          items << { key: "ticketing-#{i}", topic: "Ticketing", tone: alert.tone == :amber ? :amber : :pink, text: alert.headline,
                     action: first && { path: first[:path] } }
        end
      end
      if @home_attention
        a = @home_attention
        items << { key: "settle", topic: "Money", tone: :gray, text: "#{a[:days]} #{'day'.pluralize(a[:days])} to settle up", action: { path: (a[:oldest_day] ? manage_money_settle_up_day_path(a[:oldest_day]) : manage_money_settle_up_path) } } if a[:days].positive?
        items << { key: "pay", topic: "Money", tone: :pink, text: "#{helpers.number_to_currency(a[:payouts_amount])} to pay", action: { path: manage_money_payouts_path } } if a[:payouts].positive?
        # Past due, both ways, and sales tax returns to file: Money showed
        # these and Home didn't (Tim, 2026-12-05).
        if a[:bills_overdue].positive?
          items << { key: "bills", topic: "Money", tone: :amber, text: "#{helpers.number_to_currency(a[:bills_overdue_amount])} in bills past due",
                     detail: "#{helpers.pluralize(a[:bills_overdue], 'bill')} due before today.", action: { path: manage_money_bills_path } }
        end
        if a[:incoming_overdue].positive?
          items << { key: "incoming", topic: "Money", tone: :amber, text: "#{helpers.number_to_currency(a[:incoming_overdue_amount])} overdue to you",
                     detail: "#{helpers.pluralize(a[:incoming_overdue], 'payment')} past due.", action: { path: manage_money_incoming_path(window: "1m") } }
        end
        if (tax = sales_tax_to_file)
          items << { key: "sales-tax", topic: "Money", tone: :amber, text: "#{helpers.pluralize(tax[:count], 'sales tax return')} to file",
                     detail: tax[:detail], action: { path: manage_ticket_taxes_path } }
        end
        if (forms = forms_1099_to_do)
          items << { key: "1099s", topic: "Money", tone: :amber, text: forms[:text], detail: forms[:detail],
                     action: { path: manage_money_tax_1099s_path(tax_year: forms[:year]) } }
        end
        items.concat(contracts_written_items)
      end
      if pro_manager && Current.organization.feature_available?(:contracts)
        c = Current.organization.contracts.where(signing_state: "out_for_signature").count
        items << { key: "contracts", topic: "Contracts", tone: :gray, text: "#{c} #{'contract'.pluralize(c)} out for signature", action: { path: manage_contracts_path } } if c.positive?
      end
      # A contract of this user's own, with another organization, that can
      # be connected to this one (ContractConnections.offer!): theirs alone
      # to see, and gone once they connect it or say "Not now".
      # One line however many there are, to the organization's Contracts,
      # where they are placed together (contracts_with_you/_to_place): DK had the same line
      # twice, with nothing saying which show each was.
      offers = ContractConnections.offers_for(Current.user, Current.organization)
      if offers.any?
        senders = offers.map { |contract| contract.organization.name }.uniq.to_sentence
        shows = offers.filter_map { |contract| (contract.production&.name || contract.production_name).presence }.uniq.to_sentence
        items << { key: "connect-#{offers.first.id}", topic: "Contracts", tone: :pink,
                   text: if offers.one?
                           "Your show is booked at #{senders}: you can connect that contract to your organization, #{Current.organization.name}"
                         else
                           "You have #{offers.size} contracts with #{senders} to connect to your organization, #{Current.organization.name}"
                         end,
                   detail: offers.one? ? "Its dates and their ticket sales would appear here, in a production of yours." : "#{shows}. Their dates and ticket sales would appear here.",
                   action: { path: manage_contracts_with_you_path } }
      end
      # What the contracts other organizations wrote with them need now:
      # a signature, ticket sales to report, a payment that's due, images
      # and details, a bank account, a W-9 (ContractToDos; Tim, 2026-12-05).
      # The same lines as the To do on Contracts, each going straight to
      # where it is done.
      ContractToDos.in_organization(Current.user, Current.organization).items.each_with_index do |item, i|
        items << { key: "contract-#{item.kind}-#{i}", topic: item.topic, tone: item.tone, text: item.words, detail: item.detail, action: { path: item.path } }
      end
      items.concat(home_status_examples(items.map { |i| i[:key] })) if params[:all_actions].present? && (Rails.env.development? || Current.user.superadmin?)
      items.sort_by { |i| [ TOPIC_ORDER.index(i[:topic]) || 99, TONE_ORDER[i[:tone]] || 9 ] }
    end

    # The sales tax returns whose period has ended and that aren't marked
    # paid (SalesTaxReturns#to_file), or nil. Working them out reads every
    # sale of the period, so the answer is kept for an hour, and for no
    # longer than the next return marked paid.
    def sales_tax_to_file
      organization = Current.organization
      stamp = organization.sales_tax_remittances.pick(Arel.sql("COUNT(*)"), Arel.sql("MAX(updated_at)"))
      Rails.cache.fetch([ "home-sales-tax", organization.id, stamp, Date.current ], expires_in: 1.hour) do
        returns = SalesTaxReturns.new(organization)
        to_file = returns.taxes.any? ? returns.to_file : []
        first = to_file.first
        if first
          due = first.due_on ? ", #{first.late? ? 'was due' : 'due'} #{first.due_on.strftime('%B %-d')}" : ""
          more = to_file.size > 1 ? ", and #{to_file.size - 1} more" : ""
          { count: to_file.size, detail: "#{first.period_label}, #{helpers.number_to_currency(first.to_pay_cents / 100.0)}#{due}#{more}." }
        else
          { count: 0 }
        end
      end.then { |found| found if found[:count].positive? }
    end

    # The next step on last year's 1099s (Tax::YearEndSteps; Tim, 2026-12-28),
    # or nil. Working out who needs one reads the whole year's pay, so the
    # answer is kept for an hour, and for no longer than the next change to a
    # 1099, a W-9, or the payer details.
    def forms_1099_to_do
      organization = Current.organization
      return unless organization.feature_available?(:money)

      count_and_latest = [ Arel.sql("COUNT(*)"), Arel.sql("MAX(updated_at)") ]
      stamp = [ organization.tax_form_1099s.pick(*count_and_latest), organization.w9_submissions.pick(*count_and_latest), organization.tax_setting&.updated_at ]
      Rails.cache.fetch([ "home-1099s", organization.id, stamp, Date.current ], expires_in: 1.hour) do
        steps = Tax::YearEndSteps.new(organization)
        steps.any? ? { text: steps.words, detail: steps.detail, year: steps.year } : {}
      end.presence
    end

    # What the contracts this organization WROTE are waiting on it for (Tim,
    # 2026-12-05): one signed and ready to send, or whose signature request
    # ran out; a contractor's date request or request to connect nobody has
    # answered; a request for more comps. They were on Contracts and on a
    # date's ticket page, not on Home.
    def contracts_written_items
      organization = Current.organization
      items = []
      if organization.feature_available?(:contracts)
        to_send = organization.contracts.where(signing_state: "awaiting_send").where.not(status: %w[cancelled completed])
                              .includes(:contractor, :production).order(:updated_at).to_a
        if to_send.one?
          contract = to_send.first
          name = contract.production_name.presence || contract.production&.name || contract.contractor_name
          ran_out = contract.current_version&.expired?
          items << { key: "contract-send", topic: "Contracts", tone: :pink,
                     text: ran_out ? "#{name}: the signature request ran out. Send it again" : "#{name} is signed and ready to send to #{contract.contractor_name}",
                     action: { path: manage_contract_path(contract) } }
        elsif to_send.any?
          items << { key: "contract-send", topic: "Contracts", tone: :pink, text: "#{to_send.size} contracts are signed and ready to send",
                     detail: to_send.first(3).map { |contract| contract.production_name.presence || contract.production&.name || contract.contractor_name }.to_sentence,
                     action: { path: manage_contracts_path } }
        end

        asked = ContractDateRequest.where(organization_id: organization.id, status: "open").includes(contract: [ :contractor, :production ]).order(:created_at).to_a
        if asked.one?
          request = asked.first
          items << { key: "contract-date-request", topic: "Contracts", tone: :pink,
                     text: "#{request.contract.contractor_name} is waiting for your answer to #{request.request_phrase}",
                     action: { path: manage_contract_path(request.contract) } }
        elsif asked.any?
          items << { key: "contract-date-request", topic: "Contracts", tone: :pink, text: "#{asked.size} date requests from contractors are waiting for your answer",
                     detail: asked.map { |request| request.contract.contractor_name }.uniq.first(3).to_sentence, action: { path: manage_contracts_path } }
        end

        connecting = ContractConnection.requested.where(contract_id: organization.contracts.select(:id)).includes(contract: [ :contractor, :production ]).to_a
        connecting.each do |connection|
          contract = connection.contract
          items << { key: "contract-connect-request-#{connection.id}", topic: "Contracts", tone: :pink,
                     text: "#{contract.contractor_name} requested to connect #{contract.production_name.presence || contract.production&.name || 'a contract'} to their organization",
                     action: { path: manage_contract_path(contract) } }
        end
      end

      # Whoever runs Ticketing decides these, on the date's page there.
      if OrganizationAccess.allows?(Current.user, organization, :ticketing, :manage)
        comps = CompRequest.waiting.where(organization_id: organization.id).includes(ticket_listing: :show).order(:created_at).to_a
        if comps.any?
          first = comps.first
          date = first.ticket_listing.show.date_and_time.strftime("%b %-d")
          items << { key: "comp-requests", topic: "Ticketing", tone: :pink,
                     text: comps.one? ? "A request for #{CompRequestNotices.more_comps(first.quantity)} is waiting for your answer" : "#{comps.size} requests for more comps are waiting for your answer",
                     detail: comps.one? ? "#{first.ticket_listing.display_title}, #{date}" : "The oldest is for #{first.ticket_listing.display_title}, #{date}",
                     action: { path: manage_ticket_listing_path(first.ticket_listing) } }
        end
      end
      items
    end

    # One of every kind the box can show, for looking at them all at once.
    def home_status_examples(present)
      [
        { key: "vacancies", topic: "Casting", tone: :red, text: "2 open vacancies", detail: "Host, Thu Oct 29 · Ghoul, Sat Oct 31", action: { path: manage_casting_path } },
        { key: "notify", topic: "Casting", tone: :amber, text: "3 shows' cast not notified yet", action: { path: manage_casting_path } },
        { key: "signups", topic: "Sign-ups", tone: :pink, text: "12 audition sign-ups to review", action: { path: manage_signups_path } },
        { key: "staffing", topic: "Staffing", tone: :red, text: "Staffing is a draft · 1 can't make it", action: { path: manage_staffing_scheduling_path } },
        { key: "staffing-open", topic: "Staffing", tone: :amber, text: "3 open slots", action: { path: manage_staffing_scheduling_path } },
        { key: "hours", topic: "Staffing", tone: :gray, text: "4 people's hours to approve", action: { path: manage_staffing_timesheets_path } },
        { key: "ticketing-canceled", topic: "Ticketing", tone: :amber, text: "Halloween o' Weens is canceled but people hold tickets", action: { path: manage_ticketing_path } },
        { key: "ticketing-moved", topic: "Ticketing", tone: :amber, text: "Laugh-Along, Live! moved after people bought tickets", action: { path: manage_ticketing_path } },
        { key: "ticketing-refund", topic: "Ticketing", tone: :amber, text: "1 refund didn't go through", action: { path: manage_ticketing_path } },
        { key: "ticketing-dispute", topic: "Ticketing", tone: :amber, text: "1 disputed charge", action: { path: manage_ticketing_path } },
        { key: "ticketing-withdrawal", topic: "Ticketing", tone: :amber, text: "A withdrawal to your bank didn't go through", action: { path: manage_ticketing_path } },
        { key: "financials", topic: "Money", tone: :gray, text: "2 shows that need financials", action: { path: manage_money_financials_path } },
        { key: "pay", topic: "Money", tone: :pink, text: "$380.00 to pay", action: { path: manage_money_payouts_path } },
        { key: "1099s", topic: "Money", tone: :amber, text: "Four 1099s to review", detail: "Each person's copy and the IRS filing are due February 1, 2027.", action: { path: manage_money_tax_1099s_path } },
        { key: "contracts", topic: "Contracts", tone: :gray, text: "1 contract out for signature", action: { path: manage_contracts_path } },
        { key: "connect", topic: "Contracts", tone: :pink, text: "Your show is booked at Stars & Garters: you can connect that contract to #{Current.organization.name}",
          detail: "Its dates and their ticket sales would appear here, in a production of yours.", action: { path: my_contracts_path } },
        { key: "contract-sign", topic: "Contracts", tone: :pink, text: "Review and sign Laugh-Along, Live!", detail: "Stars & Garters sent it for your signature.", action: { path: manage_contracts_with_you_path } },
        { key: "contract-assets", topic: "Contracts", tone: :pink, text: "Add images and details for Laugh-Along, Live!", detail: "Stars & Garters still requires: Tagline.", action: { path: manage_contracts_with_you_path } },
        { key: "contract-pay", topic: "Money", tone: :amber, text: "Pay Stars & Garters $50.00 for Laugh-Along, Live!", detail: "Rehearsal, due Oct 28, 2026.", action: { path: manage_contracts_with_you_path } },
        { key: "contract-bank", topic: "Money", tone: :pink, text: "Connect a bank account for #{Current.organization.name}",
          detail: "What Stars & Garters pays under its contract with #{Current.organization.name} is deposited in a bank account, and #{Current.organization.name} doesn't have one yet.",
          action: { path: manage_contract_income_path } }
      ].reject { |i| present.include?(i[:key]) }.map { |i| i.merge(example: true) }
    end

    # The three manager checks below also follow a role (OrganizationAccess):
    # on a page of a section, someone whose access is a role's grid gets in
    # when the grid gives them that section. require_module_access! has
    # already refused what the grid doesn't allow (a change with only view,
    # anything with none), so a role that reaches here may go on. What must
    # stay the owner's and managers' whatever role someone holds uses
    # ensure_owner_or_manager_only.
    #
    # A role with only view passes on a page that reads, in a Pro section:
    # there the manager check stands in front of everything, reading
    # included. A free section's controllers already leave their reading
    # pages out of the check, so what reaches it there is a change, or the
    # form for one, and takes manage.
    def role_opens_this_page?
      level = OrganizationAccess.role_level_for_controller(Current.user, Current.organization, controller_path)
      return true if level == "manage"

      level == "view" && (request.get? || request.head?) &&
        !OrganizationAccess::FREE_MODULES.include?(OrganizationAccess.module_for_controller(controller_path))
    end

    def ensure_user_is_manager
      return if role_opens_this_page?

      # Check if we're in a production-specific context
      production = instance_variable_get(:@production) || Current.production

      if production
        # Check production-specific permission
        unless Current.user&.manager_for_production?(production)
          send_home "You do not have permission to access that page."
        end
      else
        # Fall back to checking default role for production company
        send_home "You do not have permission to access that page." unless Current.user&.manager?
      end
    end

    def ensure_user_is_global_manager
      return if role_opens_this_page?
      # Only check global manager role, not production-specific permissions
      # Used for production-company level resources (people, team, locations)
      return if Current.user&.manager?

      send_home "You do not have permission to access that page."
    end

    # Gate for features still restricted to superadmins (e.g. Staffing, pre-launch).
    def ensure_user_is_superadmin
      return if Current.user&.superadmin?

      send_home "That area isn't available yet."
    end

    # Gate for org owner/manager-only areas (e.g. Staffing). Superadmins always pass.
    def ensure_org_owner_or_manager
      return if role_opens_this_page?

      ensure_owner_or_manager_only
    end

    # The owner and managers, whatever role anyone else holds: people and
    # invitations, billing, the organization's own settings, archiving or
    # deleting a production, and the like.
    def ensure_owner_or_manager_only
      return if Current.user&.superadmin?
      return if Current.organization&.manageable_by?(Current.user)

      # The same words the Pro sections use (Manage::PaidFeatureGate): a
      # viewer was told two different things for the same reason.
      send_home "That part of CocoScout is for your organization's managers."
    end

    # A link (an email, a push, a bookmark) brought someone from My into
    # production mode: the page says so, with Exit (V1.1 plan §0a; Tim kept
    # Exit, 2026-10-20). Only a full page load, never a frame or a fetch.
    def note_mode_switch
      return unless Current.user && real_page_load?
      return unless NativeAppVersion.production_mode?(request.user_agent)

      # Or an opener (a message, a notification) just switched the organization
      # or the mode for this page: say so, once (Tim, 2026-10-21: with Don't
      # ask again there'd be no other sign).
      @switched_to = flash[:switched_to].presence
      @switched_into_production_mode = Current.organization.present? && (@switched_to.present? || came_from_my?)
    end

    # Coming from My only when this browser AND the account both say so: a
    # stale cookie alone (another web view, another tab, an old browser)
    # showed the notice on every page in production mode (Tim, 2026-10-28).
    # Every production-mode page load sets both back to "manage".
    def came_from_my?
      last_mode == "my" && Current.user.last_mode.to_s != "manage"
    end

    def track_last_dashboard
      return unless Current.user.present? && real_page_load?
      # Someone with no organization (a performer who tapped into producer
      # setup) must keep landing on My at sign-in, or every login drops them
      # back into setup with no way out.
      return unless Current.organization || Current.user.accessible_organizations.exists?

      last_dashboard_prefs = cookies.encrypted[:last_dashboard]
      # Reset if it's an old string value instead of a hash
      last_dashboard_prefs = {} unless last_dashboard_prefs.is_a?(Hash)
      last_dashboard_prefs[Current.user.id.to_s] = "manage"
      cookies.encrypted[:last_dashboard] = { value: last_dashboard_prefs, expires: 1.year.from_now }
      remember_mode("manage")
    end

    def ensure_user_has_access_to_company
      # Ensure user has at least some role/access to the current production company
      return if Current.user&.has_access_to_current_company?

      redirect_to my_dashboard_path, alert: "You do not have access to this production company."
    end

    def ensure_user_has_access_to_production
      # Ensure the user is allowed to open the production in context. Uses
      # can_access_production? (not accessible_productions) so archived productions
      # remain openable by managers/viewers — otherwise a stale/archived selection
      # in Current.production would bounce them off org-level pages too.
      production = instance_variable_get(:@production) || Current.production
      return unless production

      return if Current.user.can_access_production?(production)

      redirect_to manage_productions_path, alert: "You do not have access to this production."
    end

    def check_production_access
      # Explicit check for @production after it's been set in child controller
      return if Current.user.can_access_production?(@production)

      redirect_to manage_productions_path, alert: "You do not have access to this production."
    end

    private

    # A builder that is the whole window (the newsletter's three steps and a
    # template's builder): layouts/full_screen with no bar of its own, since
    # the page draws its bar inside its own script's reach. In the app, the
    # app's bar is the way back and the page keeps the app's frame. The
    # action calls full_screen_editor!, and the controller names
    # full_screen_editor_layout as that action's layout.
    def full_screen_editor!
      @hide_sidebar = !turbo_native_app?
    end

    def full_screen_editor_layout
      @hide_sidebar ? "full_screen" : resolve_layout
    end

    # Where someone goes when a page isn't theirs: Home, with the reason. A
    # page's JSON fetch gets a 403 instead, so it doesn't follow the
    # redirect and ask for Home as JSON, and the reason doesn't wait as a
    # notice on their next page (Sentry 4963fb53, 2026-12-13).
    def send_home(notice)
      return head(:forbidden) if request.format.json?

      redirect_to manage_path, notice: notice
    end

    def offer_tell_people
      batch = Current.show_change_batch
      return unless batch && response.redirect?
      return if response.location.to_s.include?("/manage/show-changes/")
      return unless ShowChange.exists?(batch: batch)

      flash[:show_changes_batch] = batch
    end

    def show_manage_sidebar
      @show_manage_sidebar = true
    end

    def show_manage_header_only
      @show_manage_header_only = true
    end

    def require_current_organization
      # The org-level dashboard (this base controller's own index) handles a
      # missing org itself — the org picker. Subclasses (contracts, casting, …)
      # must NOT be let through, or they crash on a nil org (e.g. while
      # impersonating a contractor who has no organization).
      return if instance_of?(Manage::ManageController) && action_name == "index"
      return if controller_name == "organizations" && %w[new create index show].include?(action_name)
      return if controller_name == "select"
      # Producer setup exists precisely for users who have no organization yet.
      return if controller_name == "producer_setup"

      return if Current.organization

      # Store the user's intended destination so we can redirect back after org setup.
      # Only store specific deep-link paths — not the generic /manage landing page,
      # which would create a misleading "you were trying to do X" context.
      # Explicitly check GET (Rails routes HEAD like GET, but request.get? is false
      # on HEAD — being explicit makes the intent obvious and Brakeman happy).
      if request.get? || request.head?
        if request.fullpath == manage_path || request.fullpath == "#{manage_path}/"
          session.delete(:manage_onboarding_intent)
        else
          session[:manage_onboarding_intent] = request.fullpath
        end
      end

      redirect_to select_organization_path and return
    end

    def redirect_to_intent_or(fallback_path, **options)
      intent = session.delete(:manage_onboarding_intent)
      redirect_to(intent || fallback_path, **options)
    end

    # Guarantee the current user has a Person and that it belongs to the given
    # organization. Shared by org creation and producer setup.
    def ensure_person_in_organization!(organization)
      if Current.user.person.nil?
        person = Person.create!(
          email: Current.user.email_address,
          first_name: Current.user.email_address.split("@").first.titleize,
          last_name: ""
        )
        Current.user.update(person: person)
      end

      organization.people << Current.user.person unless organization.people.include?(Current.user.person)
    end

    # Shared data fetchers for use across controllers
    def fetch_locations
      Rails.cache.fetch(locations_cache_key, expires_in: 10.minutes) do
        Current.organization.locations.active.order(:created_at).to_a
      end
    end

    def locations_cache_key
      max_updated = Current.organization.locations.maximum(:updated_at)
      [ "locations_v1", Current.organization.id, max_updated ]
    end

    def fetch_team_members
      Rails.cache.fetch(team_cache_key, expires_in: 10.minutes) do
        members = Current.organization.users
                         .joins(:organization_roles)
                         .includes(:default_person, :organization_roles)
                         .where(organization_roles: { organization_id: Current.organization.id,
                                                      company_role: %w[manager viewer member] })
                         .distinct
        members.sort_by { |user| user == Current.user ? [ 0, "" ] : [ 1, user.email_address.downcase ] }
      end
    end

    def team_cache_key
      max_role_updated = OrganizationRole.where(organization: Current.organization).maximum(:updated_at)
      max_user_updated = Current.organization.users.maximum(:updated_at)
      [ "team_members_v1", Current.organization.id, Current.user.id, max_role_updated, max_user_updated ]
    end

    # Helper for child controllers to safely find production
    # Returns true if production was found, false if redirected
    # Also syncs Current.production and session when production is found from URL
    def find_production_or_redirect(production_id)
      unless Current.organization
        redirect_to select_organization_path, alert: "Please select an organization first."
        return false
      end

      @production = Current.organization.productions.find_by(id: production_id)
      unless @production
        redirect_to manage_productions_path, alert: "Production not found."
        return false
      end

      # Sync Current.production and session with the URL-based production
      sync_current_production(@production)
      true
    end

    # Syncs Current.production and session to match the given production
    # Call this after setting @production from URL params
    def sync_current_production(production)
      return unless production && Current.user && Current.organization

      Current.production = production
      session[:current_production_id_for_organization] ||= {}
      session[:current_production_id_for_organization]["#{Current.user.id}_#{Current.organization.id}"] = production.id

      # Feed the production picker's cross-device "recently used" list.
      Current.user.touch_recent_production(production.id)
    end
  end
end
