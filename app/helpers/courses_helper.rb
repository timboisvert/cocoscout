# frozen_string_literal: true

# The public course page, in the storefront's words and numbers.
module CoursesHelper
  # How a course's longer words are set wherever a student reads them: the
  # description and each instructor's bio, in one size, line spacing, and
  # paragraph spacing. The description's look is the one both use (Tim,
  # 2026-12-24: the bio's open line spacing was the odd one out).
  COURSE_WORDS = "prose prose-sm max-w-none text-gray-700"

  def course_words_class = COURSE_WORDS

  # The day a run's first session is on, in the organization's time zone.
  def course_run_first_day(offering)
    first = offering.offering_shows.filter_map(&:date_and_time).min
    first&.in_time_zone(CoursePrices.zone(offering.production.organization))&.to_date
  end

  # What one run of a course is called beside its course, which every run
  # shares its name with (Tim, 2026-12-09, reading three rows all named
  # "Card Magic for Beginners": "those are the same course with ... different
  # runs, right?"): "Run starting January 10, 2027".
  def course_run_words(offering)
    day = course_run_first_day(offering)
    return "Run with no sessions yet" unless day

    "Run #{day >= CoursePrices.today(offering) ? 'starting' : 'that started'} #{day.strftime('%B %-d, %Y')}"
  end

  # "Starting January 17, 2027", for a list of a course's runs.
  def course_run_short_words(offering)
    day = course_run_first_day(offering)
    return "No sessions yet" unless day

    "#{day >= CoursePrices.today(offering) ? 'Starting' : 'Started'} #{day.strftime('%B %-d, %Y')}"
  end

  # Where a run stands, as the pill beside its name: its words and its colors.
  def course_run_state_pill(run)
    case run.status
    when "draft" then [ "Draft", "bg-gray-100 text-gray-700" ]
    when "open" then run.full? ? [ "Full", "bg-gray-100 text-gray-700" ] : [ "Open", "bg-green-100 text-green-800" ]
    when "closed" then [ "Registration closed", "bg-amber-100 text-amber-800" ]
    when "completed" then [ "Completed", "bg-blue-100 text-blue-800" ]
    when "cancelled" then [ "Cancelled", "bg-red-100 text-red-700" ]
    else [ "Archived", "bg-gray-100 text-gray-700" ]
    end
  end

  # A run's sections, down the left of its page (the courses refresh,
  # 2026-12-21: never its sessions, since every session has the same
  # students). To approve and Waitlist are listed while someone is in them,
  # and Sessions when the run has more than one.
  def course_run_sections(run, current)
    to_approve = CourseApproval.waiting(run).count
    in_line = run.waitlist_entries.where(status: %w[waiting offered invited]).count
    next_list = run.open? ? CourseWaitlistEntry.next_run_list.in_line.where(production_id: run.production_id).count : 0
    # A draft nobody has registered for opens on what was set, not on a list of students.
    first = run.draft? && run.course_registrations.none? ? { label: "Draft" } : { label: "Students", badge: run.confirmed_registrations_count }
    sections = [ { key: :students, path: manage_course_offering_path(run), **first } ]
    sections << { key: :approve, label: "To approve", path: manage_course_offering_approvals_path(run), badge: to_approve } if to_approve.positive? || current == :approve
    if in_line.positive? || next_list.positive? || current == :waitlist || run.waitlist_entries.where(status: "claimed").exists?
      sections << { key: :waitlist, label: "Waitlist", path: manage_course_offering_waitlist_path(run), badge: in_line }
    end
    sections << { key: :sessions, label: "Sessions", path: manage_course_offering_sessions_path(run), badge: run.sessions.count } if run.sessions.count > 1 || current == :sessions
    sections << { key: :money, label: "Money", path: manage_course_money_path(run) }
    sections.each { |section| section[:active] = section[:key] == current }
  end

  # The way down to a course's pages, as ticketing's are written (Ticketing /
  # Productions / the production / Settings): Courses / the course / the run,
  # with the page's own name last ("Settings"). The course's crumb opens
  # Courses at that course's card, since a course has no page but its settings.
  def course_breadcrumbs(production, run: nil)
    crumbs = [ [ "Courses", manage_course_offerings_path ], [ production.name, manage_course_offerings_path(anchor: "course-#{production.id}") ] ]
    crumbs << [ course_run_words(run), manage_course_offering_path(run) ] if run
    crumbs
  end

  # A run's schedule in a line, for a student: what its sessions share and
  # nothing they do not. "Sundays at 1:00 PM, starting January 17, 2027"
  # when every session is on that weekday at that time, "Sundays, starting
  # January 17, 2027" when the times differ, and "Starts Sunday, January 17,
  # 2027" when the weekdays do. One session is named whole.
  def course_schedule_heading(sessions)
    times = sessions.filter_map(&:date_and_time).sort
    first = times.first
    return "Dates to come" unless first
    return first.strftime("%A, %B %-d, %Y") if times.one?
    return "Starts #{first.strftime('%A, %B %-d, %Y')}" unless times.map(&:wday).uniq.one?

    clocks = times.map { |time| time.strftime("%-l:%M %p") }.uniq
    "#{first.strftime('%A')}s#{" at #{clocks.first}" if clocks.one?}, starting #{first.strftime('%B %-d, %Y')}"
  end

  # What one registration costs, all in: the course, its tax, and the fees a
  # student pays on top, adding up to the price shown (CoursePricing's own
  # math). One row means nothing to break down.
  def course_price_breakdown(offering, price_cents = offering.current_price_cents)
    quote = CoursePricing.quote(offering, price_cents)
    rows = [ [ "Course", quote.base_cents ] ]
    rows << [ quote.tax.label, quote.tax_cents ] if quote.tax_cents.positive?
    rows << [ "Fees", quote.buyer_fee_cents ] if quote.buyer_pays?
    TicketingHelper::PriceBreakdown.new(rows: rows, total_cents: quote.total_cents)
  end

  # The price a student is shown: all in, or the course's own price when
  # the organization shows prices before taxes and fees (Courses settings →
  # Fees), as TicketPricing.shown_price_cents does for a ticket.
  def course_shown_price_cents(offering, price_cents = offering.current_price_cents)
    return price_cents if offering.production.organization.course_prices_before_extras? || offering.pay_what_you_can?

    CoursePricing.quote(offering, price_cents).total_cents
  end

  # What stands beside the shown price, in a ticket's own words
  # (TicketingHelper#ticket_price_note). All in: what it includes ("incl.
  # taxes & fees", "incl. fees", "incl. tax"). Before taxes and fees: what
  # is added ("+ taxes & fees", "+ fees", "+ tax"). Tax that is inside the
  # price is "incl. tax" either way, and a price that is the whole price has
  # no note. The tax's own name is in the breakdown the price opens.
  def course_price_note(offering, price_cents = offering.current_price_cents)
    quote = CoursePricing.quote(offering, price_cents)
    taxed = quote.tax_cents.positive?
    tax_added = taxed && quote.tax.mode == "added"
    fees = quote.buyer_pays?
    extras = if fees && tax_added then "taxes & fees"
    elsif fees then "fees"
    elsif tax_added then "tax"
    end
    if offering.production.organization.course_prices_before_extras?
      return "+ #{extras}" if extras

      taxed ? "incl. tax" : nil
    elsif extras
      "incl. #{extras}"
    elsif taxed
      "incl. tax"
    end
  end

  # The lines a registration was paid in: the course, then its tax and the
  # fees paid on top (muted).
  def course_registration_lines(registration)
    lines = [ [ registration.pay_what_you_can? ? "Course fee, pay what you can" : "Course fee", registration.amount_cents, false ] ]
    lines << [ CourseTax.quote(registration.course_offering).label, registration.tax_cents, true ] if registration.tax_cents.to_i.positive?
    lines << [ "Fees", registration.buyer_fee_cents, true ] if registration.buyer_fee_cents.to_i.positive?
    lines
  end

  # The data a pricing form carries so its fee box (fee-calculator) works out
  # a registration the way CoursePricing will: who pays the fees, and the
  # organization's tax on courses.
  def course_fee_calculator_data(organization, fee_mode)
    tax = TicketTaxSetting.current(organization, kind: "courses")
    { controller: "fee-calculator", fee_calculator_fee_mode_value: fee_mode,
      fee_calculator_tax_bps_value: tax.set? ? TicketTaxSetting.to_bps(tax.percent) : 0,
      fee_calculator_tax_mode_value: tax.mode.presence || "added",
      fee_calculator_platform_cents_value: CoursePricing.fee_cents(organization),
      fee_calculator_platform_words_value: CoursePricing.fee_words(organization) }
  end

  # "Sales tax 10.25%", for the fee box's tax row.
  def course_tax_label(organization)
    tax = TicketTaxSetting.current(organization, kind: "courses")
    tax.set? ? "#{tax.name.presence || 'Tax'} #{format('%g', tax.percent.to_d)}%" : nil
  end

  # "7:00 – 9:00 PM" / "11:30 AM – 1:00 PM" / "7:00 PM".
  def course_session_time(show)
    starts = show.date_and_time
    return starts.strftime("%-l:%M %p") unless show.duration_minutes.present?

    ends = starts + show.duration_minutes.minutes
    if starts.strftime("%p") == ends.strftime("%p")
      "#{starts.strftime('%-l:%M')} – #{ends.strftime('%-l:%M %p')}"
    else
      "#{starts.strftime('%-l:%M %p')} – #{ends.strftime('%-l:%M %p')}"
    end
  end
end
