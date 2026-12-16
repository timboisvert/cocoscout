# frozen_string_literal: true

module WhatsNewHelper
  # 24 by 24, drawn with a line (shared/whats_new/_icon).
  WHATS_NEW_ICONS = {
    "megaphone" => '<path d="M3 10.5v3A1.5 1.5 0 0 0 4.5 15H7l10 4.500v-15L7 9H4.500A1.500 1.500 0 0 0 3 10.500z"/><path d="M7.500 15.200 9 20.500h2.600l-1.300-4"/><path d="M20.500 9.500a4 4 0 0 1 0 5"/>',
    "key" => '<circle cx="8" cy="15" r="4"/><path d="m11 12 8.500-8.500M16 7l3 3"/>',
    "calendar" => '<rect x="3" y="4.500" width="18" height="16.500" rx="2"/><path d="M3 9.500h18M8 2.500v4M16 2.500v4"/>',
    "phone" => '<rect x="6" y="2.500" width="12" height="19" rx="2.500"/><path d="M11 18.500h2"/>',
    "envelope" => '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="m3 7 9 6 9-6"/>',
    "bell" => '<path d="M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9"/><path d="M10 21a2 2 0 0 0 4 0"/>',
    "person" => '<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0 1 16 0"/>',
    "ticket" => '<path d="M3 8a2 2 0 0 0 2-2h14a2 2 0 0 0 2 2v2a2 2 0 0 0 0 4v2a2 2 0 0 0-2 2H5a2 2 0 0 0-2-2v-2a2 2 0 0 0 0-4z"/>',
    "star" => '<path d="m12 3 2.700 5.700 6.300.800-4.600 4.300 1.200 6.200-5.600-3-5.600 3 1.200-6.200L3 9.500l6.300-.800z"/>'
  }.freeze

  def whats_new_icon(name, classes: "w-[18px] h-[18px]", width: 2)
    tag.svg(raw(WHATS_NEW_ICONS.fetch(name.to_s, WHATS_NEW_ICONS["megaphone"])), class: "flex-none #{classes}", viewBox: "0 0 24 24", fill: "none", stroke: "currentColor",
            "stroke-width": width, "stroke-linecap": "round", "stroke-linejoin": "round", "aria-hidden": true)
  end

  # "Today", "December 10", and the year once it isn't this one.
  def whats_new_date(time)
    date = time.in_time_zone.to_date
    return "Today" if date == Date.current

    date.strftime(date.year == Date.current.year ? "%B %-d" : "%B %-d, %Y")
  end

  def whats_new_time(time) = time.in_time_zone(Superadmin::WhatsNewController::ZONE).strftime("%B %-d at %-l:%M %p")

  # An item's buttons, for where this reader is. The app page is left out
  # inside the apps: they have the app, and it only took them Home.
  def whats_new_main_button?(item) = item.opens_anything? && !(item.opens == "place" && whats_new_app_page_here?(item.place))
  def whats_new_second_button?(item) = item.second_button? && !whats_new_app_page_here?(item.second_place)
  def whats_new_app_page_here?(place) = place == "app_page" && turbo_native_app?

  # This reader's public profile address, as people say it; a sample one in superadmin's preview.
  def whats_new_address(sample: false)
    return "cocoscout.com/danamorris" if sample

    person = Current.user&.person
    profile_address_words(person) if person&.public_key.present?
  end
end
