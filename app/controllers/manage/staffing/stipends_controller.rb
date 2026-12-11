# frozen_string_literal: true

module Manage
  module Staffing
    # Stipends (Tim, 2026-12-11): a fixed amount paid to someone on staff on a
    # schedule, for work agreed on. A stipend offers only the options the
    # organization's rules offer (Staffing settings → Stipends), starting on
    # their defaults; a rule with one option offered is fixed. Setting one up
    # and changing it is the owner's and managers'; a role that views
    # Staffing sees them.
    class StipendsController < Manage::ManageController
      before_action :ensure_stipends_on
      before_action :ensure_owner_or_manager_only, except: %i[index show]
      before_action :set_stipend, except: %i[index new create]

      def index
        @rules = StipendRules.for(Current.organization)
        stipends = Current.organization.stipends.includes(:person, :amount_changes, payments: :payout_contribution).order(:created_at).to_a
        @show_ended = params[:ended] == "1"
        @ended, @stipends = stipends.partition(&:ended?)
        @next_payments = @stipends.to_h { |s| [ s.id, next_payment(s) ] }
        @reports_to_approve = StipendPayment.awaiting_approval(Current.organization)
        @per_month_cents = @stipends.reject(&:paused?).sum { |s| monthly_cents(s) }
      end

      def show
        @payments = @stipend.payments.includes(payout_contribution: :payout_batch).order(pay_on: :desc, kind: :asc).to_a
        @member = @stipend.staff_member
      end

      def new
        @rules = StipendRules.for(Current.organization)
        @member = Current.organization.organization_staff_members.active.find_by(person_id: params[:person_id]) if params[:person_id]
        @members = Current.organization.organization_staff_members.active.includes(:person).sort_by { |m| m.display_name.to_s.downcase }
        @stipend = Current.organization.stipends.new(defaults_from(@rules).merge(person: @member&.person, starts_on: Date.current))
      end

      def create
        @rules = StipendRules.for(Current.organization)
        @stipend = Current.organization.stipends.new(stipend_attributes(@rules).merge(created_by: Current.user))
        if @stipend.save
          @stipend.sync_payments!
          StipendNotices.started(@stipend)
          @stipend.request_due_reports!
          redirect_to manage_staffing_stipend_path(@stipend), notice: "#{@stipend.person.name}'s stipend is set up: #{@stipend.terms_words}."
        else
          @members = Current.organization.organization_staff_members.active.includes(:person).sort_by { |m| m.display_name.to_s.downcase }
          @member = Current.organization.organization_staff_members.find_by(person_id: @stipend.person_id)
          flash.now[:alert] = @stipend.errors.full_messages.to_sentence
          render :new, status: :unprocessable_content
        end
      end

      # The terms, kept to what the rules offer now. The amount changes
      # from a date (change_amount), so it isn't here.
      def edit
        @rules = StipendRules.for(Current.organization)
      end

      def update
        @rules = StipendRules.for(Current.organization)
        attrs = stipend_attributes(@rules, keep: @stipend).except(:person_id, :amount_cents)
        attrs.delete(:starts_on) if attrs[:starts_on].nil? || @stipend.payments.any?(&:on_run?)
        if @stipend.update(attrs)
          @stipend.sync_payments!
          @stipend.request_due_reports!
          redirect_to manage_staffing_stipend_path(@stipend), notice: "Saved. Payments not yet on a payout run follow the new terms."
        else
          flash.now[:alert] = @stipend.errors.full_messages.to_sentence
          render :edit, status: :unprocessable_content
        end
      end

      def change_amount
        cents = dollars_to_cents(params[:amount])
        on = parse_date(params[:effective_on]) || Date.current
        unless cents&.positive?
          return redirect_to manage_staffing_stipend_path(@stipend), alert: "Enter the new amount."
        end

        change = @stipend.amount_changes.find_or_initialize_by(effective_on: on)
        change.update!(amount_cents: cents, changed_by: Current.user, note: params[:note].presence)
        @stipend.amount_changes.reset
        @stipend.sync_payments!
        redirect_to manage_staffing_stipend_path(@stipend),
                    notice: "The amount is #{helpers.stipend_money(cents)} from #{on.strftime('%B %-d, %Y')}. Payments already on a run or paid keep theirs."
      end

      def pause
        from = parse_date(params[:paused_from]) || Date.current
        until_on = params[:until] == "date" ? parse_date(params[:paused_until]) : nil
        if until_on && until_on < from
          return redirect_to manage_staffing_stipend_path(@stipend), alert: "The pause has to end after it starts."
        end

        @stipend.update!(paused_from: from, paused_until: until_on)
        @stipend.sync_payments!
        words = until_on ? "from #{from.strftime('%B %-d')} through #{until_on.strftime('%B %-d, %Y')}" : "from #{from.strftime('%B %-d, %Y')} until you resume it"
        redirect_to manage_staffing_stipend_path(@stipend), notice: "Paused #{words}. Nothing is paid for those days."
      end

      def resume
        on = Date.current
        until_on = @stipend.paused_from && @stipend.paused_from > on ? nil : on - 1
        until_on ? @stipend.update!(paused_until: until_on) : @stipend.update!(paused_from: nil, paused_until: nil)
        @stipend.sync_payments!
        redirect_to manage_staffing_stipend_path(@stipend), notice: "Resumed. Payments start again from today."
      end

      def end_stipend
        on = parse_date(params[:ends_on]) || Date.current
        if on < @stipend.starts_on
          return redirect_to manage_staffing_stipend_path(@stipend), alert: "It can't end before it started."
        end

        last_period = params[:last_period].to_s
        @stipend.update!(partial: last_period) if StipendRules.for(Current.organization).offered?("partial", last_period)
        @stipend.end_on!(on, by: Current.user)
        over = @stipend.payments.overpaid.upcoming.sum(:amount_cents)
        notice = "#{@stipend.person.name}'s stipend ends on #{on.strftime('%B %-d, %Y')}."
        notice += " #{helpers.stipend_money(-over)} paid ahead past that day comes off their next pay." if over.negative?
        redirect_to manage_staffing_stipend_path(@stipend), notice: notice
      end

      private

      def ensure_stipends_on
        return if Current.organization&.stipends_enabled?

        redirect_to manage_staffing_settings_section_path(section: "stipends"), notice: "Turn stipends on in Staffing settings to use them."
      end

      def set_stipend
        @stipend = Current.organization.stipends.find(params[:id])
      end

      # A new stipend's terms: the rules' defaults and pay days.
      def defaults_from(rules)
        frequency = rules.default("frequency")
        {
          frequency: frequency, pay_days: rules.pay_days_for(frequency), pay_weekday: rules.weekday,
          amount_basis: rules.default("amount_basis"), pays_for: rules.default("pays_for"),
          partial: rules.default("partial"), report: rules.default("report"),
          approval_required: rules.default("approval") == "required"
        }
      end

      # The form's terms, kept to the rules: a choice the rules don't offer
      # falls to their default (or, editing, to what the stipend has, if the
      # rules still offer it).
      def stipend_attributes(rules, keep: nil)
        p = params.fetch(:stipend, {})
        pick = lambda do |choice, value|
          value = value.to_s
          return value if rules.offered?(choice, value)

          current = keep && current_value(keep, choice)
          current && rules.offered?(choice, current) ? current : rules.default(choice)
        end

        frequency = pick.call("frequency", p[:frequency])
        attrs = {
          person_id: p[:person_id],
          title: p[:title].to_s.strip,
          work_description: p[:work_description].to_s.strip.presence,
          amount_cents: dollars_to_cents(p[:amount]),
          frequency: frequency,
          amount_basis: pick.call("amount_basis", p[:amount_basis]),
          pays_for: pick.call("pays_for", p[:pays_for]),
          partial: pick.call("partial", p[:partial]),
          report: pick.call("report", p[:report]),
          approval_required: pick.call("approval", p[:approval]) == "required",
          starts_on: parse_date(p[:starts_on]),
          ends_on: p[:ends] == "date" ? parse_date(p[:ends_on]) : nil
        }
        attrs.merge(pay_day_attributes(frequency, p, rules))
      end

      def current_value(stipend, choice)
        case choice
        when "approval" then stipend.approval_required? ? "required" : "none"
        else stipend.public_send(choice)
        end
      end

      def pay_day_attributes(frequency, p, rules)
        day = ->(value) { value.to_i >= StipendRules::LAST_DAY ? StipendRules::LAST_DAY : value.to_i.clamp(1, 28) }
        case frequency
        when "monthly"
          { pay_days: [ day.call(p[:monthly_day].presence || rules.monthly_day) ], pay_weekday: nil }
        when "twice_monthly"
          days = Array(p[:twice_days]).reject(&:blank?).map { |d| day.call(d) }.uniq.sort
          { pay_days: days.size == 2 ? days : rules.twice_days, pay_weekday: nil }
        when "times_monthly"
          days = p[:times_days].to_s.split(/[^0-9a-z]+/i).reject(&:blank?).filter_map { |d| d =~ /\Alast\z/i ? StipendRules::LAST_DAY : (day.call(d) if d =~ /\A\d+\z/) }.uniq.sort
          { pay_days: days.presence || rules.times_days, pay_weekday: nil }
        else
          { pay_days: [], pay_weekday: (p[:weekday].presence || rules.weekday).to_i.clamp(0, 6) }
        end
      end

      def next_payment(stipend)
        stipend.payments.select { |p| p.pay? && p.adjustable? }.min_by(&:pay_on)
      end

      # What it pays in a month, for the list's total: per month as entered,
      # or a typical month's payments.
      def monthly_cents(stipend)
        amount = stipend.current_amount_cents
        case stipend.frequency
        when "weekly" then (amount * 52 / 12.0).round
        when "biweekly" then (amount * 26 / 12.0).round
        else stipend.per_month? ? amount : amount * stipend.pay_days.size
        end
      end

      def dollars_to_cents(value)
        text = value.to_s.gsub(/[^0-9.]/, "")
        return nil if text.blank?

        (BigDecimal(text) * 100).round.to_i
      rescue ArgumentError
        nil
      end

      def parse_date(value)
        value.present? ? Date.parse(value.to_s) : nil
      rescue Date::Error
        nil
      end
    end
  end
end
