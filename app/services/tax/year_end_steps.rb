# frozen_string_literal: true

module Tax
  # What is left to do on last year's 1099s, from January 1 until every one is
  # filed (Tim, 2026-12-28): Home's Actions box, the count on the Taxes page's
  # tile, and the notifications to managers (Form1099Notices) all read it here,
  # so they can't disagree.
  #
  # People who need a 1099 that nobody has created count only while the year
  # is the one being worked on (January and February): an organization that
  # sends its 1099s some other way isn't reminded all year. One that was
  # created here stays until it is filed or voided.
  class YearEndSteps
    # In the order they are done. The first with anything in it is the next.
    STEPS = %i[create review send mail file w9].freeze
    STAGES = { to_review: :review, ready_to_send: :send, ready_to_mail: :mail, sent: :file, mailed: :file, waiting_on_w9: :w9 }.freeze
    NUMBER_WORDS = %w[Zero One Two Three Four Five Six Seven Eight Nine Ten Eleven Twelve].freeze

    attr_reader :organization, :today, :year

    # roster: the year's YearRoster, when the page has already built it.
    def initialize(organization, today: Date.current, roster: nil)
      @organization = organization
      @today = today
      @year = today.year - 1
      @roster = roster
    end

    # { create: 2, review: 4, ... }, every step, zeros included.
    def counts
      @counts ||= begin
        tally = organization.tax_form_1099s.for_year(year).not_void.map { |form| STAGES[form.stage] }.compact.tally
        STEPS.index_with { |step| tally[step].to_i }.merge(create: people_without_one)
      end
    end

    def any? = counts.values.any?(&:positive?)

    # Each person with a 1099 not finished: the count on the Taxes tile.
    def total = counts.values.sum

    def next_step = STEPS.find { |step| counts[step].positive? }

    def due_on = Calendar.nec_due_date(year)

    def late? = today > due_on

    # Home's line. A small number is written out, since "4 1099s" reads as
    # one long number.
    def words
      step = next_step or return
      count = counts[step]
      return who_needs if step == :create

      forms = "#{NUMBER_WORDS[count] || count} #{'1099'.pluralize(count)}"
      case step
      when :review then "#{forms} to review"
      when :send then "#{forms} ready to send"
      when :mail then "#{forms} to print and mail"
      when :file then late? ? "#{forms} still to file with the IRS" : "#{forms} to file with the IRS by #{due_on.strftime('%B %-d')}"
      when :w9 then "#{forms} waiting on a W-9"
      end
    end

    # "10 people need a 2026 1099"
    def who_needs
      count = counts[:create]
      "#{count} #{'person'.pluralize(count)} #{count == 1 ? 'needs' : 'need'} a #{year} 1099"
    end

    def detail
      due = "Each person's copy and the IRS filing #{late? ? 'were' : 'are'} due #{due_on.strftime('%B %-d, %Y')}."
      return due unless next_step == :create && !organization.tax_setting&.ready_for_1099s?

      "Add your payer details first, with a phone number. #{due}"
    end

    # Everything left, for a notification: "2 to create, 4 to review, and 3 to send".
    def still_to_do
      labels = { create: "to create", review: "to review", send: "to send", mail: "to print and mail", file: "to file with the IRS", w9: "waiting on a W-9" }
      labels.filter_map { |step, label| "#{counts[step]} #{label}" if counts[step].positive? }.to_sentence
    end

    private

    def people_without_one
      return 0 unless Calendar.working_tax_year(today) == year

      (@roster || YearRoster.new(organization, year)).needs.count { |row| row.form.nil? }
    end
  end
end
