# frozen_string_literal: true

module Tax
  # Everyone an organization paid personally in a tax year, sorted by the
  # question the Money → Taxes pages answer (Tim, 2026-11-28): who needs a
  # 1099, who is close, and who needs none. One person gets one 1099 for
  # everything the organization paid them, so a person paid as staff and as a
  # performer is one row with both kinds on it.
  #
  #   roster = Tax::YearRoster.new(organization, 2026)
  #   roster.needs / roster.close / roster.none
  #   roster.class_summary   # by what people were paid as
  #   roster.totals          # each person once
  class YearRoster
    # From here up to the year's line a person is "close": December's pay
    # could take them over it.
    CLOSE_FROM_CENTS = 1_000_00

    # What people were paid as: the class's name, one person's tag, and what
    # the money is called.
    KINDS = {
      staff: { label: "Staff", tag: "Staff", pay: "Staff pay" },
      show: { label: "Performers", tag: "Performer", pay: "Show pay" },
      contract: { label: "Contract people", tag: "Contract", pay: "Contract payments" },
      instructor: { label: "Instructors", tag: "Instructor", pay: "Class pay" }
    }.freeze

    Row = Struct.new(:person, :staff_member, :total_cents, :kind_cents, :reimbursement_cents, :w9, :w9_requested_at,
                     :w9_last_reminded_at, :form, :group, :none_reason, keyword_init: true) do
      def kinds
        kind_cents.keys
      end

      def display_name
        staff_member&.display_name.presence || person.name
      end

      def w9?
        w9.present?
      end

      def corporation?
        w9&.corporation? || false
      end

      # Marked in Staffing as not needing a W-9 (paid through payroll, say).
      def w9_excused?
        w9.nil? && staff_member&.tax_form_exempt? ? true : false
      end

      # A W-9 can be requested through CocoScout only from someone who can
      # sign in and has an email address.
      def requestable?
        return false if w9? || w9_excused?

        staff_member ? StaffW9Requester.requestable?(staff_member) : PerformerW9Requester.requestable?(person)
      end
    end

    attr_reader :organization, :year

    def initialize(organization, year)
      @organization = organization
      @year = year.to_i
    end

    def threshold_cents
      @threshold_cents ||= TaxForm1099.threshold_cents(year)
    end

    def close_from_cents
      CLOSE_FROM_CENTS
    end

    # Every person paid more than $0 in the year, and anyone with a 1099 for
    # it, largest amount first.
    def rows
      @rows ||= build_rows
    end

    def row_for(person_id)
      rows.find { |row| row.person.id == person_id.to_i }
    end

    # Missing W-9s first, then the amount, largest first.
    def needs
      @needs ||= rows.select { |row| row.group == :needs }.sort_by { |row| [ row.w9? ? 1 : 0, -row.total_cents ] }
    end

    def close
      @close ||= rows.select { |row| row.group == :close }
    end

    def none
      @none ||= rows.select { |row| row.group == :none }
    end

    # By what people were paid as. A person counts in every class they were
    # paid as, so the classes add up to more than #totals.
    def class_summary
      KINDS.map do |kind, words|
        {
          kind: kind, label: words[:label],
          paid: rows.count { |row| row.kinds.include?(kind) },
          need: needs.count { |row| row.kinds.include?(kind) },
          w9_on_file: needs.count { |row| row.kinds.include?(kind) && row.w9? },
          close: close.count { |row| row.kinds.include?(kind) }
        }
      end
    end

    # Each person once.
    def totals
      { paid: rows.size, need: needs.size, need_cents: needs.sum(&:total_cents), w9_on_file: needs.count(&:w9?), close: close.size }
    end

    private

    def build_rows
      earnings = Tax::YearEarnings.for(organization, year).select { |_, result| result.net_cents.positive? }
      forms = organization.tax_form_1099s.for_year(year).not_void.includes(:w9_submission).order(:id).index_by(&:person_id)
      person_ids = (earnings.keys + forms.keys).uniq
      people = Person.where(id: person_ids).includes(:user).index_by(&:id)
      members = organization.organization_staff_members.active.where(person_id: person_ids)
                            .includes(:w9_submissions, organization: :tax_setting, person: :user).index_by(&:person_id)
      w9s = TaxForm1099.current_w9s(organization, person_ids)
      requests = W9Request.where(organization: organization, person_id: person_ids).index_by(&:person_id)

      person_ids.filter_map do |id|
        person = people[id]
        next if person.nil?

        result = earnings[id]
        member = members[id]
        request = requests[id]
        row = Row.new(
          person: person, staff_member: member,
          total_cents: result&.net_cents.to_i,
          kind_cents: ordered_kinds(result),
          reimbursement_cents: result&.reimbursement_cents.to_i,
          w9: w9s[id],
          w9_requested_at: member ? member.w9_requested_at : request&.requested_at,
          w9_last_reminded_at: member ? member.w9_last_reminded_at : request&.last_reminded_at,
          form: forms[id]
        )
        row.group, row.none_reason = group_for(row)
        row
      end.sort_by { |row| [ -row.total_cents, row.display_name.to_s.downcase ] }
    end

    # The kinds in the pages' order, nonzero only.
    def ordered_kinds(result)
      return {} if result.nil?

      kinds = result.kinds_cents
      KINDS.keys.each_with_object({}) { |kind, ordered| ordered[kind] = kinds[kind] if kinds[kind].to_i.nonzero? }
    end

    # A 1099 that exists (a manager may have created one anyway) always puts
    # its person with the people who need one. Otherwise: at or over the
    # line and not a corporation.
    def group_for(row)
      return [ :needs, nil ] if row.form
      return [ :none, :corporation ] if row.total_cents >= threshold_cents && row.corporation?
      return [ :needs, nil ] if row.total_cents >= threshold_cents
      return [ :close, nil ] if row.total_cents >= CLOSE_FROM_CENTS

      [ :none, :under ]
    end
  end
end
