# frozen_string_literal: true

# What a performer's "My shows this month" post is made from (Profile
# refresh, piece 10): the month, their name and address, the dates they are
# cast in that month from today on, and the pictures they can put on it.
# The picture itself is drawn in the browser (profile_post_controller.js);
# nothing is stored.
#
# The dates are the ones their public profile would list
# (ProfileComingDates): nobody is announced before they were told, and an
# organization that hides its cast hides it here too. Their own "Show on
# profile" switch for coming dates is not asked: a post is theirs to make.
# A date they hid is left out of it, so it isn't posted by accident.
class ProfilePost
  include Rails.application.routes.url_helpers

  # The picture is 1080 wide; a headshot is sent no bigger than it is drawn.
  PICTURE = { resize_to_limit: [ 1080, 1350 ], format: :jpeg, saver: { quality: 88 } }.freeze

  attr_reader :person

  # month: "2027-01", one of the months offered; anything else is this month.
  def initialize(person, month: nil, at: Time.current, address: nil, link: nil)
    @person = person
    @at = at
    @address = address
    @link = link
    @month = months.find { |first| first.strftime("%Y-%m") == month.to_s } || months.first
  end

  # This month and the next: a post for January is made in late December.
  def months
    first = @at.to_date.beginning_of_month
    [ first, first.next_month ]
  end

  attr_reader :month

  def month_name = month.strftime("%B")

  def month_key = month.strftime("%Y-%m")

  def other_month = (months - [ month ]).first

  # The dates, each on the venue's own clock, soonest first.
  def entries
    @entries ||= ProfileComingDates.new(person, at: [ @at, month.beginning_of_day ].max, whatever_their_switch: true, limit: 40,
                                                through: month.end_of_month.end_of_day + 1.day)
                                   .entries.select { |entry| entry.starts_at.to_date.beginning_of_month == month }
  end

  def pictures
    @pictures ||= person.profile_headshots.select { |photo| photo.persisted? && photo.image.attached? }
                        .sort_by { |photo| [ photo.is_primary ? 0 : 1, photo.position.to_i, photo.id ] }
  end

  # Everything the script draws from.
  def data
    {
      person: person.id, month: month_name, month_key: month_key, month_number: month.month, year: month.year,
      days: month.end_of_month.day, first_weekday: month.wday, first_day: [ @at.to_date, month ].max.day,
      name: person.name, headline: person.headline.to_s.strip.presence, address: @address, link: @link,
      dates: entries.map { |entry| date_for(entry) },
      pictures: pictures.each_with_index.map { |photo, index| picture_for(photo, index) }
    }
  end

  # "8 PM", "10:30 PM": the hour as a poster gives it.
  def self.clock(time) = time.strftime(time.min.zero? ? "%-l %p" : "%-l:%M %p")

  private

  # The show, where, and when. Never the role they are cast in (Tim,
  # 2026-12-14: "I don't want the role on any of these").
  def date_for(entry)
    starts = entry.starts_at
    show = entry.show
    {
      key: "show-#{show.id}", day: starts.day, weekday: starts.strftime("%a"), title: entry.name,
      venue: (show.is_online? ? "Online" : show.place_name.presence || (Show::TO_BE_ANNOUNCED if show.place_to_be_announced?)), time: self.class.clock(starts), from: "You are cast"
    }
  end

  def picture_for(photo, index)
    {
      key: "headshot-#{photo.id}", name: index.zero? ? "Your main headshot" : "Another photo from your profile",
      url: rails_storage_proxy_path(photo.picture(PICTURE), only_path: true),
      thumb: rails_storage_proxy_path(photo.picture(:thumb), only_path: true)
    }
  end
end
