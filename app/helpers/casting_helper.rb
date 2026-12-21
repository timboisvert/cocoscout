module CastingHelper
  # ---- Casting mode vocabulary --------------------------------------------
  #
  # A role-based production fills "roles"; an act-based one casts "acts" in a
  # "lineup". Every view that names the unit goes through these so the words
  # follow the casting mode. Pass the Show when rendering one event (a show
  # may override its production's mode) and the Production for
  # production-wide pages.

  # "role" / "roles" / "Role" / "Roles" — or "act" / "acts" / "Act" / "Acts".
  def casting_unit(context, plural: false, capitalize: false)
    word = context&.act_based? ? "act" : "role"
    word = word.pluralize if plural
    capitalize ? word.capitalize : word
  end

  # The name of the structure being edited: "Roles" or "Running order".
  def casting_structure_label(context)
    context&.act_based? ? "Running order" : "Roles"
  end

  # Running-order numbers for a lineup, { role_id => n }, breaks omitted.
  # Compute once per page and pass into Role#display_name(number:). With
  # show:, the numbers are for that show — empty when it isn't cast by acts.
  def lineup_numbers(roles, show: nil)
    return {} if show && !show.act_based?

    Role.lineup_numbers_for(roles)
  end

  # "Act 3 · Magic" in an act-based lineup, the plain name otherwise.
  # Accepts the precomputed lineup_numbers hash to avoid a query per role,
  # and show: so a production role read inside an overridden show follows
  # that show's mode.
  def role_display_name(role, numbers = nil, show: nil)
    return "" unless role

    role.display_name(number: numbers && numbers[role.id], show: show)
  end

  # How one person's assignments read when listed together: in an act-based
  # show same-named acts group — "Magic (Act 3)", "2 acts as Magic (Acts 1
  # and 3)" — while a role-based show lists the distinct role names. Takes
  # assignments (or roles); pass the show's precomputed lineup_numbers when
  # labelling many people at once. See ActAssignmentLabeler.
  def act_assignment_labels(assignments, show:, numbers: nil)
    ActAssignmentLabeler.labels(assignments, show: show, numbers: numbers)
  end

  # The word between a name and one of those labels: "Tim as Magic (Act 3)",
  # "Tim in 2 acts as Magic (Acts 1 and 3)".
  def cast_as_word(label)
    ActAssignmentLabeler.connector(label)
  end

  # Maps a role's assignments onto its display slots (1..quantity).
  #
  # Exact in-range positions claim their slot first; everything else
  # (nil/0 position, duplicate position, out-of-range position) fills the
  # remaining slots in order. Overfull roles extend past quantity rather
  # than hiding anyone, so a cast assignment is never dropped from display
  # because of bad position data.
  #
  # Returns a hash of slot_position => assignment. Render with:
  #   slots = cast_assignments_by_slot(role, assignments)
  #   total = cast_total_slots(role, slots)
  #   (1..total).each { |i| slots[i] ... }
  def cast_assignments_by_slot(role, assignments)
    quantity = role.quantity || 1
    slots = {}
    unplaced = []

    Array(assignments).sort_by { |a| a.position || 0 }.each do |a|
      pos = a.position
      if pos.present? && pos >= 1 && pos <= quantity && slots[pos].nil?
        slots[pos] = a
      else
        unplaced << a
      end
    end

    next_slot = 1
    unplaced.each do |a|
      next_slot += 1 while slots[next_slot]
      slots[next_slot] = a
      next_slot += 1
    end

    slots
  end

  # Number of slots to render for a role: its quantity, extended if
  # overfull position data pushed assignments past the last slot.
  def cast_total_slots(role, slots)
    [ role.quantity || 1, slots.keys.max || 0 ].max
  end

  # ---- The casting board --------------------------------------------------

  # "6 of 9 cast"
  def cast_so_far(progress) = "#{progress[:filled]} of #{progress[:total]} cast"

  # How many people have something to hear: cast and not told, or told and
  # no longer cast. Someone with two acts is one person, and a guest is none.
  def cast_to_notify(show)
    (show.unnotified_cast_members.reject(&:guest?).map { |cast| [ cast.assignable_type, cast.assignable_id ] }.uniq + show.removed_cast_members).size
  end

  # What a person's card says about each recent date, oldest first: cast,
  # needed a replacement (shown only to whoever sees those), or still to come.
  def casting_moments(history)
    ahead = Time.current + 3.months
    missed = Array(history.misses).select { |miss| miss.show.date_and_time <= ahead }
    missed_shows = missed.map { |miss| miss.show.date_and_time }.to_set
    cast = history.dates.reject { |on| missed_shows.include?(on.at) }.map { |on| { kind: :cast, at: on.at, production_id: on.production_id, production: on.production, as: on.as.to_sentence } }
    coming = history.coming_dates.select { |on| on.at < ahead && missed_shows.exclude?(on.at) }.map { |on| { kind: :coming, at: on.at, production_id: on.production_id, production: on.production, as: on.as.to_sentence } }
    gone = missed.map do |miss|
      show = miss.show
      after = miss.filled_by ? "#{miss.filled_by.name} replaced them." : ((miss.open? || miss.finding_replacement?) && show.date_and_time.future? ? "Still looking for a replacement." : "Nobody replaced them.")
      { kind: :missed, at: show.date_and_time, production_id: show.production_id, production: show.production.name, as: miss.role&.name.to_s, after: after }
    end
    (cast + coming + gone).sort_by { |moment| moment[:at] }
  end

  # One line of time for a person's card: the past six months, today two
  # thirds of the way along, and the three months to come. A dot is a date
  # they were cast on, a ring is one still to come, and an amber dot is one
  # they needed a replacement for. A dot from another production carries
  # data-other, which "Only <this production>" hides.
  def casting_timeline(moments, production)
    now = Time.current
    from = now - CastingHistory::RECENT
    upto = now + 3.months
    at = ->(time) { (12 + ((time - from) / (upto - from)) * 416).round(1) }
    parts = [ tag.line(x1: 12, y1: 34, x2: at.call(now), y2: 34, stroke: "#9ca3af", "stroke-width": 2),
              tag.line(x1: at.call(now), y1: 34, x2: 428, y2: 34, stroke: "#9ca3af", "stroke-width": 2, "stroke-dasharray": "3 4") ]
    month = from.beginning_of_month + 1.month
    while month < upto
      parts << tag.line(x1: at.call(month), y1: 29, x2: at.call(month), y2: 39, stroke: "#9ca3af", "stroke-width": 1)
      parts << tag.text(month.strftime(month.month == 1 ? "%b %Y" : "%b"), x: at.call(month), y: 58, "text-anchor": "middle", "font-size": 12, fill: "#4b5563")
      month += 1.month
    end
    parts << tag.line(x1: at.call(now), y1: 16, x2: at.call(now), y2: 44, stroke: "#111827", "stroke-width": 2)
    parts << tag.text("Today", x: at.call(now), y: 11, "text-anchor": "middle", "font-size": 12, "font-weight": 600, fill: "#111827")
    look = { cast: { r: 5.5, fill: "#ec4899", stroke: "#fff", "stroke-width": 1.5 }, missed: { r: 5.5, fill: "#d97706", stroke: "#fff", "stroke-width": 1.5 }, coming: { r: 4.5, fill: "#fff", stroke: "#ec4899", "stroke-width": 2 } }
    moments.select { |moment| moment[:at] >= from }.each do |moment|
      words = [ moment[:at].strftime("%A, %B %-d"), moment[:production], moment[:as].presence ].compact.join(" · ")
      words += { cast: "", coming: ". Still to come.", missed: ". Needed a replacement. #{moment[:after]}" }.fetch(moment[:kind])
      # Each dot says what it was when it's pointed at or tabbed to (casting_board_controller#tip)
      parts << tag.circle(cx: at.call(moment[:at]), cy: 34, tabindex: 0, class: "outline-none focus-visible:stroke-gray-900 group-data-[only]/recent:data-[other]:hidden",
                          data: { tip: words, other: (moment[:production_id] != production.id).presence }, "aria-label": words, **look.fetch(moment[:kind]))
    end
    tag.svg(safe_join(parts), viewBox: "0 0 440 64", class: "block w-full", role: "group", "aria-label": "The past six months and the next three")
  end

  # What a spot that holds another show is called: a contracted show, with
  # whose it is when the contract says, or an existing show.
  def guest_show_words(guest)
    contract = guest.space_rental&.contract
    return "Existing show from #{guest.production.name}" unless contract

    contract.contractor_name.present? ? "Contracted show, with #{contract.contractor_name}" : "Contracted show"
  end

  # The production's name, to go under a placed show's own name: nil when
  # the show is named for its production (or carries no name of its own),
  # since the same words twice say nothing.
  def guest_show_production_name(guest)
    name = guest.production&.name.to_s.strip
    own = guest.secondary_name.to_s.strip
    name if name.present? && own.present? && own.casecmp?(name) == false
  end

  def board_pill(words, good: false)
    tag.span(words, class: "inline-flex whitespace-nowrap rounded-full px-2.5 py-0.5 text-[13px] font-medium #{good ? 'bg-green-100 text-green-800' : 'bg-gray-100 text-gray-700'}")
  end

  # A date's pill on Casting's lists and its own page: the words and the tone.
  def front_pill(row)
    case row.state
    when :notify then [ (row.waiting.positive? && row.waiting < row.people.size ? "#{row.waiting} not notified" : "Not notified"), "bg-amber-100 text-amber-900" ]
    when :done then [ row.pill, "bg-green-100 text-green-800" ]
    else [ row.pill, row.full? ? "bg-green-100 text-green-800" : (row.filled.zero? ? "bg-gray-100 text-gray-700" : "bg-amber-100 text-amber-900") ]
    end
  end

  # What a date wants, first in its dot menu. Someone to notify or replace
  # is marked (alert: true), and the menu's button carries the same dot.
  def front_first(row, production)
    cast_path = manage_casting_show_cast_path(production, row.show)
    case row.state
    when :replace then { text: "Find a replacement", path: manage_casting_vacancy_path(production, row.vacancy), alert: true }
    when :notify then { text: "Notify the cast", path: cast_path, alert: true }
    when :cast then { text: "Cast this date", path: cast_path }
    end
  end

  # Casting Settings' sections, one list on every page of a production's
  # casting settings (Tim, 2026-12-18: "the settings are everywhere and
  # they don't follow our standards"). Who you cast from and the roles keep
  # their own controllers and addresses, and are drawn in the same frame.
  def casting_settings_sections(production)
    [ { key: "how", label: "How you cast", path: manage_casting_settings_section_path(production_id: production, section: "how") },
      { key: "cast_from", label: "Who you cast from", path: manage_casting_talent_pool_path(production) },
      { key: "roles", label: casting_structure_label(production), path: manage_casting_order_path(production) },
      { key: "dates", label: "Dates", path: manage_casting_settings_section_path(production_id: production, section: "dates") },
      { key: "attendance", label: "Attendance", path: manage_casting_settings_section_path(production_id: production, section: "attendance") } ]
  end

  # One date's casting settings: the same frame, each thing the date can do
  # its own way marked "Changed" when it does.
  def casting_date_settings_sections(production, show)
    changed = show.uses_custom_casting_source? || show.uses_custom_casting_mode?
    # The date's running order is changed on its cast page.
    [ { key: "casting", label: "Casting", path: manage_casting_show_settings_path(production, show), badge: (changed ? "Changed" : nil) } ]
  end

  def casting_date_breadcrumbs(production, show)
    [ [ "Casting", manage_casting_path ], [ production.name, manage_casting_production_path(production) ],
      [ show.date_and_time.strftime("%A, %b %-d"), manage_casting_show_cast_path(production, show) ] ]
  end

  # The bar across a date's casting settings, as a date's ticket settings have.
  def casting_date_settings_banner(production, show)
    safe_join([ tag.strong("Settings for #{show.date_and_time.strftime('%A, %B %-d')} only."), " ",
                "Anything you leave as it is uses #{possessive(production.name)} casting settings. ",
                link_to("Change them for every date", manage_casting_settings_path(production), class: "font-medium underline hover:text-pink-700") ])
  end

  # "View show", "View rehearsal": the menu item that opens the date itself
  def front_view_words(show) = "View #{front_kind(show)}"

  # What a date is, in the menu's words: "show", "rehearsal", "open mic".
  def front_kind(show) = show.event_type.to_s.humanize.downcase.presence || "event"

  # A person's headshot or initials, or a guest's initials from their name.
  FACE_SIZES = { 7 => "h-7 w-7 text-[11px]", 9 => "h-9 w-9 text-xs", 10 => "h-10.5 w-10.5 text-sm", 14 => "h-14 w-14 text-lg" }.freeze
  def face_for(who, size: 9)
    classes = "#{FACE_SIZES.fetch(size)} flex-none rounded-lg"
    headshot = who.safe_headshot_variant(:thumb) if who.respond_to?(:safe_headshot_variant)
    return image_tag(headshot, alt: "", loading: "lazy", class: "#{classes} object-cover") if headshot

    initials = who.is_a?(String) ? who.split.values_at(0, -1).uniq.map { |word| word.to_s[0] }.join.upcase : who.initials
    tag.span(initials, class: "#{classes} flex items-center justify-center bg-gray-200 font-bold text-gray-600", "aria-hidden": true)
  end

  # A show that sits in a date's order, among the faces: its production's
  # poster, or a dashed tile while no show is chosen. The size of a face.
  def show_tile_for(role, size: 9)
    classes = "#{FACE_SIZES.fetch(size)} flex-none rounded-lg"
    poster = role.guest_show&.production&.safe_poster_variant(:small)
    return image_tag(poster, alt: "", loading: "lazy", class: "#{classes} object-cover") if poster

    look = role.guest_show ? "bg-pink-100 text-pink-700" : "border border-dashed border-gray-400 bg-white text-gray-600"
    tag.span(class: "#{classes} flex items-center justify-center #{look}", "aria-hidden": true) do
      tag.svg(class: "h-4 w-4", viewBox: "0 0 24 24", fill: "none", stroke: "currentColor", "stroke-width": 2) do
        tag.path("stroke-linecap": "round", "stroke-linejoin": "round", d: "M4 6h16v12H4zM4 10h16M9 6v4M15 6v4")
      end
    end
  end

  # The table's running total: every spot on its dates, and how many of the
  # filled ones were chosen on this table.
  def casting_table_tally(board)
    here = board.here
    "#{board.total_filled} of #{board.total_spots} spots cast#{", #{here} of them here" if here.positive?}"
  end
end
