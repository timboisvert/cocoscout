# frozen_string_literal: true

# A show's Settings sections (manage/shows/edit), in order: the one list the
# side list, the phone's section picker, the panels, and every link to a
# section go by, as ProductionsHelper#production_edit_tabs is for a
# production's. The two pages share their groups and their order (Tim,
# 2026-12-01: "The left navs are so different, the ordering's different"):
# Details, People, Business, Public, and the Danger Zone apart. A show
# booked by a contract has no Casting and no Public Listing, as its
# production has none.
module ShowSettingsHelper
  SHOW_TAB_LABELS = {
    basic: "Basic Information", schedule: "Schedule", location: "Location", visual_assets: "Visual Assets", linked: "Linked Events", accessibility: "Accessibility",
    casting: "Casting", tickets: "Tickets", services: "Services", public_listing: "Public Listing", danger_zone: "Danger Zone"
  }.freeze
  SHOW_TAB_GROUPS = {
    basic: "Details", schedule: "Details", location: "Details", visual_assets: "Details", linked: "Details", accessibility: "Details",
    casting: "People", tickets: "Business", services: "Business", public_listing: "Public"
  }.freeze

  def show_edit_tabs(show, user = Current.user)
    production = show.production
    tabs = %i[basic schedule location visual_assets linked accessibility]
    tabs << :casting if production.castable?
    tabs << :tickets
    tabs << :services if production.organization.services_available_to?(user)
    tabs << :public_listing unless production.type_third_party?
    tabs << :danger_zone
    tabs
  end

  # The contract a date is under on the organization's side: the booking
  # that holds its room, else its production's. Nil for a date of the
  # organization's own, and for a date that follows another organization's
  # contract date (that one's Settings say so their own way).
  def show_contract(show)
    return nil if show.follows_contract?

    show.space_rental&.contract || show.production.contract
  end

  # A section's index, for ?tab= and #tab- links.
  def show_edit_tab(show, key)
    show_edit_tabs(show).index(key) || 0
  end
end
