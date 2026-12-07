# frozen_string_literal: true

# Small shared bits for the mailing list pages (Mailing lists, V1.1).
module MailingListsHelper
  # The standard bordered input (form-input-style).
  FOLLOWER_INPUT = "block w-full px-3 py-2.5 bg-white border border-gray-300 rounded-lg shadow-sm text-sm text-gray-900 " \
                   "placeholder-gray-400 focus:outline-none focus:ring-2 focus:ring-pink-500 focus:border-pink-500"

  def follower_input_class = FOLLOWER_INPUT

  def follower_count_words(count)
    pluralize(number_with_delimiter(count), "follower")
  end

  def follower_money(cents)
    number_to_currency(cents.to_i / 100.0, precision: (cents.to_i % 100).zero? ? 0 : 2)
  end

  # A list row's second line: where it collects and who can see it.
  def mailing_list_line(list, collects:)
    return "Every production's checkout · added by hand" if list.main?
    # This organization's own copy of a list shared through a contract.
    return "Shared through your contract with #{list.source_list.organization.name}" if list.received? && list.source_list
    # A list for a contractor collects from their contracted productions by itself.
    if list.for_contractor?
      total = (MailingList.contract_production_ids(list.contractor_id) | list.mailing_list_productions.pluck(:production_id)).size
      return [ "For #{list.contractor.name}", ("Collects from #{pluralize(total, 'production')}" if total.positive?),
               (list.shared_with_contractor ? "Shared" : nil) ].compact.join(" · ")
    end

    collects.to_i.positive? ? "Collects from #{pluralize(collects, 'production')}" : "Doesn't collect at checkout"
  end

  # A newsletter's time, in the organization's own time zone: "Tuesday,
  # December 8 at 9:00 AM".
  def newsletter_time(time, organization = Current.organization)
    return "" unless time

    zone = organization&.time_zone.presence || "Central Time (US & Canada)"
    time.in_time_zone(zone).strftime("%A, %B %-d at %-l:%M %p")
  end

  # A newsletter's day, in the organization's own time zone: "December 3",
  # with the year when it isn't this one.
  def newsletter_day(time, organization = Current.organization)
    return "" unless time

    zone = organization&.time_zone.presence || "Central Time (US & Canada)"
    local = time.in_time_zone(zone)
    local.strftime(local.year == Time.current.in_time_zone(zone).year ? "%B %-d" : "%B %-d, %Y")
  end

  # A rate as the reports write it: "49%", "4.5%" under ten, and a dash
  # when there is nothing to divide by.
  def newsletter_percent(rate)
    rate ? "#{number_with_precision(rate, precision: rate < 10 ? 1 : 0, strip_insignificant_zeros: true)}%" : "–"
  end

  # The line under an organization's email credits: what they are made of
  # (the ones its plan includes, and the ones it bought), in one or two
  # full sentences. On the home's small box, the Email credits page, and
  # the Buy email credits window.
  def email_credits_words(allowance)
    n = ->(number) { number_with_delimiter(number) }
    included = n.(allowance.included)
    free = allowance.free_left
    bought = allowance.paid_left
    if allowance.monthly?
      month = Date.current.strftime("%B")
      back = "#{included} more arrive on #{allowance.resets_on.strftime('%B %-d')}."
      if free.zero? && bought.zero? then "#{month}'s #{included} are used. #{back}"
      elsif free.zero? then "#{month}'s #{included} are used, so these are email credits you bought. #{back}"
      elsif bought.positive? then "#{n.(free)} are left of #{month}'s #{included}, and #{n.(bought)} are ones you bought."
      elsif free == allowance.included then "#{month}'s #{included} email credits are included in your plan."
      else "#{n.(free)} are left of #{month}'s #{included} included email credits."
      end
    elsif free.zero? && bought.zero? then "Your first #{included} are used."
    elsif free.zero? then "Your first #{included} are used, so these are email credits you bought."
    elsif bought.positive? then "#{n.(free)} are left of your first #{included}, and #{n.(bought)} are ones you bought."
    elsif free == allowance.included then "Your first #{included} email credits are included."
    else "#{n.(free)} are left of your first #{included} included email credits."
    end
  end

  # "2,140 email credits", "1 email credit".
  def email_credits_count(count)
    "#{number_with_delimiter(count)} #{count == 1 ? 'email credit' : 'email credits'}"
  end

  # The section's pages, for the row a phone picks them from
  # (manage/mailing_lists/_sections). `active` is one of the keys.
  def newsletter_sections(active)
    [
      [ "home", "Home", manage_mailing_lists_path ],
      [ "emails", "Emails", manage_follower_emails_path ],
      [ "followers", "Followers", manage_newsletter_followers_path ],
      [ "segments", "Segments", manage_segments_path ],
      [ "templates", "Templates", manage_newsletter_templates_path ],
      [ "credits", "Email credits", manage_email_credits_path ],
      [ "settings", "Settings", manage_mailing_list_settings_path ]
    ].map { |key, label, path| { label: label, path: path, active: key == active.to_s } }
  end

  # Where a follower joined, from their earliest source: "Bought The Magic
  # Toybox", "Your sign-up page", "Added by Dan Feltey".
  def follower_joined_words(source, viewer: nil)
    return "Added by hand" unless source

    who = source.added_by_person && viewer && source.added_by_person_id == viewer.id ? "you" : source.added_by_person&.name
    case source.kind
    when "checkout" then source.production ? "Bought #{source.production.name}" : "Your checkout"
    when "course" then source.production ? "Signed up for #{source.production.name}" : "A course sign-up page"
    when "signup" then "Your sign-up page"
    when "page" then "Your ticket page"
    when "upload" then who ? "A spreadsheet #{who} uploaded" : "A spreadsheet"
    when "api" then "A connected tool"
    when "contacts" then "Added from Contacts"
    when "shared" then "#{possessive(source.mailing_list&.source_list&.organization&.name || 'Another organization')} ticket sales"
    else who ? "Added by #{who}" : "Added by hand"
    end
  end

  def follower_status_chip(follower)
    case follower.status
    when "unsubscribed" then [ "Unsubscribed", "bg-amber-50 text-amber-700" ]
    when "bounced" then [ "Bounced", "bg-amber-50 text-amber-700" ]
    when "complained" then [ "Marked as spam", "bg-amber-50 text-amber-700" ]
    end
  end

  def chevron_svg
    tag.svg(class: "w-5 h-5 text-gray-400 flex-shrink-0", fill: "none", stroke: "currentColor", viewBox: "0 0 24 24", "aria-hidden": "true") do
      tag.path("stroke-linecap": "round", "stroke-linejoin": "round", "stroke-width": "2", d: "M9 5l7 7-7 7")
    end
  end
end
