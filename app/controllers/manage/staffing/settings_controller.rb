# frozen_string_literal: true

module Manage
  module Staffing
    # Org-level staffing settings, built as a routed-section page (like
    # ContractSettings / MoneySettings): each topic is its own tab with a real
    # URL. Sections: the employee agreements staff sign during onboarding (the
    # agreement-template CRUD lives in AgreementTemplatesController and
    # redirects back here), who's hidden from the Pay People grid, and the
    # org's payer details for W-9s and 1099s.
    class SettingsController < Manage::ManageController
      SECTIONS = %w[agreements pay_people stipends role_call work_times notifications taxes ticketing].freeze
      SECTION_LABELS = { "agreements" => "Staff agreements", "pay_people" => "Pay People list", "stipends" => "Stipends",
                         "role_call" => "Role Call",
                         "work_times" => "Work times", "notifications" => "Notifications",
                         "taxes" => "Taxes", "ticketing" => "Ticketing" }.freeze
      # The headings the sections sit under in the side list and the phone's
      # sheet (SectionNavHelper#section_groups).
      SECTION_GROUPS = { "agreements" => "Pay and paperwork", "pay_people" => "Pay and paperwork", "stipends" => "Pay and paperwork",
                         "taxes" => "Pay and paperwork",
                         "role_call" => "Scheduling", "work_times" => "Scheduling",
                         "notifications" => "Scheduling", "ticketing" => "Scheduling" }.freeze
      DEFAULT_SECTION = "agreements"

      before_action :set_section, only: %i[show]
      # The Taxes section holds the org's EIN — owners and managers only.
      before_action :ensure_owner_or_manager_only, if: -> { params[:section] == "taxes" || params[:updating_taxes].present? }
      # Stipends are pay: their rules are the owner's and managers' to set.
      before_action :ensure_owner_or_manager_only, if: -> { params[:updating_stipends].present? }

      def show
        case @section
        when "agreements"
          @agreement_templates = Current.organization.staff_agreement_templates.order(:name)
        when "pay_people"
          # Only active members are pickable — inactive ones are hidden from
          # the pay grid automatically.
          @active_staff_members = Current.organization.organization_staff_members.active
                                         .includes(:person).order("people.name").references(:person)
        when "role_call"
          # Every per-show role, in or out — the same set the roles page edits
          # one at a time, gathered here so the whole roster reads at a glance.
          @role_call_roles = Current.organization.house_roles.active
                                    .where(role_type: ::HouseRole.role_types[:show_specific]).ordered.to_a
        when "work_times"
          @day_part_keys = Current.organization.staffing_day_part_keys
        when "notifications"
          @notification_managers = Current.organization.contract_notification_manager_users.order(:email_address)
          @notification_selected_ids = Current.organization.staffing_notification_user_ids
        when "taxes"
          @tax_setting = Current.organization.tax_setting || Current.organization.build_tax_setting
        when "stipends"
          @stipend_rules = StipendRules.for(Current.organization)
          @running_stipends = Current.organization.stipends.running.count
        end
      end

      # Independent settings post here: the required staff agreement, the Pay
      # People exclusions, and the show-coverage assistant toggle. Each form
      # submits only its own params, so we branch on what arrived.
      def update
        if params.key?(:excluded_staff_member_ids) || params[:excluding_from_pay].present?
          update_pay_exclusions
        elsif params[:updating_coverage].present?
          update_coverage_alerts
        elsif params[:updating_role_call_roles].present?
          update_role_call_roles
        elsif params[:updating_work_times].present?
          update_work_times
        elsif params[:updating_notifications].present?
          update_notification_recipients
        elsif params[:updating_taxes].present?
          update_tax_setting
        elsif params[:updating_ticketing].present?
          update_ticket_counts
        elsif params[:updating_two_roles_pay].present?
          update_two_roles_pay
        elsif params[:updating_stipends].present?
          update_stipend_rules
        else
          update_required_agreement
        end
      end

      private

      # The sections — one real URL per section, keyed by name so adding a
      # section never moves anybody else's link.
      def sections
        SECTIONS.map do |key|
          { key: key, label: SECTION_LABELS.fetch(key, key.titleize), path: section_path(key), group: SECTION_GROUPS[key] }
        end
      end
      helper_method :sections

      def section_path(key)
        manage_staffing_settings_section_path(section: key)
      end

      def set_section
        @section = params[:section].presence || DEFAULT_SECTION
        redirect_to section_path(DEFAULT_SECTION) unless @section.in?(SECTIONS)
      end

      # Stipends on or off, and their rules: for each choice the options
      # offered and the default. Off is refused while one is running (end it
      # first), so a stipend never stops paying by a setting.
      def update_stipend_rules
        enabled = params[:stipends_enabled] == "1"
        if !enabled && Current.organization.stipends.running.where("ends_on IS NULL OR ends_on >= ?", Date.current).exists?
          return redirect_to section_path("stipends"), alert: "Stipends stay on while one is running. End them on their own pages first."
        end

        rules = params.fetch(:stipend_rules, {}).permit(offered: StipendRules::OPTIONS.keys.index_with { [] }, default: StipendRules::OPTIONS.keys).to_h
        offered = rules.fetch("offered", {}).transform_values { |list| Array(list) }
        StipendRules.write!(Current.organization, enabled: enabled, offered: offered, defaults: rules["default"],
                                                  monthly_day: params[:monthly_day], twice_days: params[:twice_days],
                                                  times_days: params[:times_days], weekday: params[:weekday])
        redirect_to section_path("stipends"),
                    notice: enabled ? "Stipend settings saved. New stipends follow them." : "Stipends are off."
      end

      # What a shift of more than one role pays (ShiftPay).
      def update_two_roles_pay
        way = params[:two_roles_pay].to_s
        Current.organization.update!(two_roles_pay: way) if ShiftPay::WAYS.key?(way)
        redirect_to section_path("pay_people"), notice: "Saved. A shift whose pay you changed yourself keeps what you chose."
      end

      # Declare whether staff must sign an agreement — and which one. Blank clears
      # the requirement. We only accept a template that belongs to this org.
      def update_required_agreement
        template_id = params[:required_staff_agreement_template_id].presence
        template = template_id && Current.organization.staff_agreement_templates.find_by(id: template_id)

        Current.organization.update!(required_staff_agreement_template: template)
        redirect_to section_path("agreements"),
                    notice: if template
                              "Staff are now required to sign “#{template.name}.”"
                            else
                              "Staff are no longer required to sign an agreement."
                            end
      end

      # The submitted checkbox set is the full excluded list — anyone active and
      # unchecked is re-included. (excluding_from_pay is a marker param so an
      # all-unchecked submit still routes here.)
      def update_pay_exclusions
        excluded_ids = Array(params[:excluded_staff_member_ids]).map(&:to_i).reject(&:zero?)
        scope = Current.organization.organization_staff_members.active
        now = Time.current
        scope.where(id: excluded_ids).update_all(excluded_from_pay: true, updated_at: now)
        scope.where.not(id: excluded_ids).where(excluded_from_pay: true).update_all(excluded_from_pay: false, updated_at: now)

        count = scope.where(excluded_from_pay: true).count
        redirect_to section_path("pay_people"),
                    notice: count.positive? ? "#{helpers.pluralize(count, 'person')} hidden from the Pay People list." : "Everyone shows on the Pay People list."
      end

      # Work times: which regions of the day (from the fixed catalog) staff mark
      # availability by and shifts fall into. The submitted checkbox set is the
      # whole pick; an all-unchecked submit goes back to the defaults. Marks
      # staff already made keep their region key — a region turned off leaves
      # those marks blocking nothing here until it's turned back on.
      # (updating_work_times is a marker param so an all-unchecked submit
      # still routes here.)
      def update_work_times
        Current.organization.update_staffing_day_part_keys!(Array(params[:day_part_keys]))
        names = Current.organization.staffing_day_parts_or_default.map { |p| p["name"] }
        redirect_to section_path("work_times"),
                    notice: Current.organization.staffing_day_parts_declared? ? "Staff get #{names.to_sentence} as shortcuts when they set their hours." : "Back to the standard Morning, Afternoon, and Evening."
      end

      # Role Call: when on, the scheduling page checks every show against the
      # show-specific roles and flags the ones still missing coverage.
      # (updating_coverage is a marker param so an unchecked box still routes
      # here and turns it off.)
      # The Role Call page saves its two boxes together (the switch, and the
      # roles every show needs), so both markers arrive in one request.
      def update_coverage_alerts
        enabled = params[:alert_uncovered_show_roles].present?
        Current.organization.update!(alert_uncovered_show_roles: enabled)
        apply_role_call_roles if params[:updating_role_call_roles].present?
        redirect_to section_path("role_call"),
                    notice: enabled ? "Role Call is on: Scheduling checks every show for what it needs." : "Role Call turned off."
      end

      # Which per-show roles Role Call actually checks. The submitted set is the
      # full included list — any per-show role left unchecked sits it out. Scoped
      # to this org's per-show roles, so a stray id can't reach anyone else's
      # roles or quietly flip a house role. (updating_role_call_roles is a marker
      # param so an all-unchecked submit still routes here.)
      def update_role_call_roles
        left_out = apply_role_call_roles
        redirect_to section_path("role_call"),
                    notice: if left_out.zero?
                              "Role Call is checking every per-show role."
                            else
                              "#{helpers.pluralize(left_out, 'role')} now sitting Role Call out."
                            end
      end

      # Returns how many per-show roles now sit Role Call out.
      def apply_role_call_roles
        scope = Current.organization.house_roles.active.where(role_type: ::HouseRole.role_types[:show_specific])
        included_ids = Array(params[:role_call_role_ids]).map(&:to_i).reject(&:zero?)
        now = Time.current
        scope.where(id: included_ids).where(include_in_role_call: false)
             .update_all(include_in_role_call: true, updated_at: now)
        scope.where.not(id: included_ids).where(include_in_role_call: true)
             .update_all(include_in_role_call: false, updated_at: now)
        scope.where(include_in_role_call: false).count
      end

      # Which managers get an in-app message when a staff member can't make a
      # shift. Store only ids that are actually current managers; empty means
      # nobody is notified. (updating_notifications is a marker param so an
      # all-unchecked submit still routes here.)
      def update_notification_recipients
        manager_ids = Current.organization.contract_notification_manager_users.pluck(:id)
        selected = Array(params[:notification_user_ids]).map(&:to_i) & manager_ids
        Current.organization.update!(staffing_notification_user_ids: selected)
        redirect_to section_path("notifications"), notice: "Notification recipients updated."
      end

      # Ticketing: whether staff see how many people to expect on their shifts
      # (ShiftExpectedAttendance). The one thing staff get from Ticketing.
      # (updating_ticketing is a marker param so an unchecked switch still
      # routes here and turns it off.)
      def update_ticket_counts
        on = params[:staff_see_ticket_counts].present?
        Current.organization.update!(staff_see_ticket_counts: on)
        redirect_to section_path("ticketing"),
                    notice: on ? "Staff see how many people to expect on their shifts." : "Staff don't see ticket counts on their shifts."
      end

      # Payer details (who issues the 1099s) and whether staff must give a W-9.
      # A blank EIN field means "keep the one on file" — it's never shown back
      # in full, so an untouched form mustn't wipe it. (updating_taxes is a
      # marker param so an unchecked W-9 box still routes here.)
      def update_tax_setting
        @tax_setting = Current.organization.tax_setting || Current.organization.build_tax_setting
        fields = %i[legal_name address_line1 address_line2 city state zip phone]
        attrs = params.slice(*fields).permit(*fields).to_h
        attrs.transform_values! { |v| v.to_s.strip.presence }
        attrs[:state] = attrs[:state]&.upcase
        attrs[:ein] = params[:ein] if params[:ein].present?
        attrs[:w9_required] = params[:w9_required].present?

        if @tax_setting.update(attrs)
          redirect_to section_path("taxes"), notice: "Tax settings saved."
        else
          @section = "taxes"
          flash.now[:alert] = "Couldn't save: #{@tax_setting.errors.full_messages.to_sentence}"
          render :show, status: :unprocessable_content
        end
      end
    end
  end
end
