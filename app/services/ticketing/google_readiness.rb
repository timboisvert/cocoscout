# frozen_string_literal: true

module Ticketing
  # Ticketing settings → On Google (the 1.7 plan's §1, step 6): which of an
  # organization's dates are ready for Google, and which need a look and why.
  #
  # "Ready" is ours to say: the date is in the sitemap (Ticketing::Sitemap)
  # and its page has what Google's event listings ask for. Whether Google
  # has taken a page in isn't something we can see, so nothing here says a
  # date "is listed on Google".
  class GoogleReadiness
    # Google's own floor for an event's image.
    MIN_IMAGE_WIDTH = 720

    # left_out: nothing the organization can fix (an online-only date).
    Row = Data.define(:listing, :problem, :left_out)

    def initialize(profile, at: Time.current)
      @profile = profile
      @at = at
    end

    def ready
      rows.select { |row| row.problem.nil? }
    end

    def need_a_look
      rows.reject { |row| row.problem.nil? }
    end

    # Every upcoming date the sitemap lists that isn't canceled: a canceled
    # date's page says so, and there's nothing to get ready.
    def rows
      @rows ||= Sitemap.dates(@profile.organization.ticket_listings, at: @at)
                       .where(shows: { canceled: false }).where.not(status: "canceled")
                       .includes(production: :production_ticketing, show: :location)
                       .order("shows.date_and_time", :id)
                       .map { |listing| row(listing) }
    end

    private

    def row(listing)
      show = listing.show
      return Row.new(listing: listing, problem: "It's online only. Google no longer lists online events, so there's nothing to fix.", left_out: true) if show.is_online

      Row.new(listing: listing, problem: problem(listing, show), left_out: false)
    end

    def problem(listing, show)
      location = show.location
      return "It has no venue with an address." if location.nil? || location.address1.blank? || location.city.blank?

      image = show.ticket_page_image
      return "It has no picture. Google wants one at least #{MIN_IMAGE_WIDTH} pixels wide." unless image

      width = image.attachment.blob&.metadata&.dig("width").to_i
      return "Its picture is #{width} pixels wide. Google wants one at least #{MIN_IMAGE_WIDTH} pixels wide." if width.positive? && width < MIN_IMAGE_WIDTH
      return "It has no end time." unless show.duration_minutes.to_i.positive?

      nil
    end
  end
end
