# frozen_string_literal: true

# Words and small pieces for the pages a performer goes through to take a
# spot or send an audition request (1.5.3, Tim's drawings P-signup,
# P-audition, P-success, P-not-open, P-my-auditions).
module PublicFormsHelper
  # "Tuesday, December 22 · 7:30 PM"
  def public_form_when(time)
    "#{time.strftime('%A, %B %-d')} · #{time.strftime('%-I:%M %p')}"
  end

  # One word for it: a spot (Tim's findings: never a slot or a position).
  # A named or timed spot keeps its name.
  # In a sentence: "spot 5" for a spot that is only a number ("You're now
  # in spot 5."), or its own name or time.
  def spot_words(slot)
    name = spot_name(slot)
    name.match?(/\A\d+\z/) ? "spot #{name}" : name.sub(/\ASpot /, "spot ")
  end

  def spot_name(slot)
    name = slot.name.to_s.strip
    name.present? && !name.match?(/\ASlot \d+\z/) ? name : "Spot #{slot.position}"
  end

  # A spot worth telling the person: a time or a name. A spot that is only
  # a number ("3", "Slot 3") is never shown to them (Tim, 12/19).
  def spot_has_its_own_name?(slot)
    name = slot&.name.to_s.strip
    name.present? && !name.match?(/\A(?:(?:slot|spot)\s*)?\d+\z/i)
  end

  # How wide the name column of a date's spot list is, so every row's
  # words start at the same place and a time ("12:00 PM") stays on one
  # line: as wide as the longest name there, between a number's width and
  # a short name's. A longer name than that wraps.
  def spot_name_width(slots)
    longest = slots.map { |slot| spot_name(slot).length }.max.to_i
    "width: #{(longest * 0.62 + 0.4).clamp(4.0, 9.0).round(2)}rem"
  end

  # How many of a sign-up date's spots are open, beside "Choose a spot"
  # ("8 of 12 open") or in a sentence ("8 of 12 spots open"). A spot held
  # back is never counted. Nil with no spots.
  def sign_up_spots_open(slots, short: false)
    return nil if slots.blank?

    open_slots = slots.reject(&:is_held?)
    total = open_slots.sum { |slot| slot.capacity.to_i }
    left = open_slots.sum(&:spots_remaining)
    return left.positive? ? "Spots are open" : "Every spot is taken" if total >= 1000

    short ? "#{left} of #{total} open" : "#{left} of #{pluralize(total, 'spot')} open"
  end

  # When a sign-up date stops taking sign-ups, as a sentence. Nil when it
  # has no closing time.
  def sign_up_closes_words(instance, show)
    closes_at = instance&.closes_at
    if closes_at.nil? then nil
    elsif closes_at <= Time.current then "Sign-ups are closed."
    elsif show && (closes_at - show.date_and_time).abs < 60 then "Sign-ups close when the show starts."
    else "Sign-ups close #{closes_at.strftime('%A, %B %-d')} at #{closes_at.strftime('%-I:%M %p')}."
    end
  end

  # "The Backroom, 1823 Main Street"
  def public_form_place(location)
    return nil unless location

    [ location.name, location.address1.presence ].compact.join(", ")
  end

  def public_form_directions_url(location)
    return nil unless location

    address = [ location.name, location.address1, location.address2, location.city, location.state, location.postal_code ].compact_blank.join(", ")
    return nil if address.blank?

    "https://www.google.com/maps/search/?api=1&query=#{ERB::Util.url_encode(address)}"
  end

  # "More from Stars & Garters": the organization's box office page, when it has one.
  def public_form_more_path(organization)
    profile = organization&.ticketing_profile
    return nil unless organization.ticketing_enabled? && profile&.slug.present?

    tickets_box_office_path(org: profile.slug)
  end

  # The audition's title as a performer sees it: its own name, or
  # "Comic-Tease! auditions" (AuditionCycle#display_name, from v1.5.3's
  # audition names; the fallback only covers this branch until it merges).
  def audition_title(cycle)
    cycle.respond_to?(:display_name) ? cycle.display_name : "#{cycle.owner_name} auditions"
  end

  # How an audition is held, as the line under its form's title says it.
  def audition_way_title(cycle)
    case cycle.auditions_by
    when "video" then "Video auditions"
    when "in_person" then "In-person auditions"
    when "choice" then "In person or by video"
    when "self_booked" then "In-person auditions"
    else "Auditions by request"
    end
  end

  # "Fridays and Saturdays, January 15 to 23": the days of the week the
  # dates fall on, and the stretch from first to last.
  def performances_summary(shows)
    times = shows.map(&:date_and_time).compact.sort
    return nil if times.empty?
    return times.first.strftime("%A, %B %-d") if times.one?

    days = times.map(&:wday).uniq.sort_by { |d| (d + 6) % 7 }.map { |d| Date::DAYNAMES[d].pluralize }
    days_words = days.size > 3 ? nil : days.to_sentence(last_word_connector: ", and ")
    first, last = times.first, times.last
    stretch = if first.month == last.month && first.year == last.year
                "#{first.strftime('%B %-d')} to #{last.strftime('%-d')}"
    elsif first.year == last.year
                "#{first.strftime('%B %-d')} to #{last.strftime('%B %-d')}"
    else
                "#{first.strftime('%B %-d, %Y')} to #{last.strftime('%B %-d, %Y')}"
    end
    [ days_words, stretch ].compact.join(", ")
  end

  # "Saturday, January 9 · 10:00 AM to 12:00 PM"
  def audition_session_when(session)
    words = public_form_when(session.start_at)
    session.end_at.present? ? "#{words} to #{session.end_at.strftime('%-I:%M %p')}" : words
  end
end
