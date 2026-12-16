# frozen_string_literal: true

# One thing in What's new (Tim, 2026-12-15), written in superadmin: a title,
# a few words, and what its button opens. It is in the What's new list for
# good once it shows; a card on Home and a notification are its writer's
# choice. WhatsNew answers what one person sees of it.
class WhatsNewItem < ApplicationRecord
  AUDIENCES = { "performers" => "Performers", "production_teams" => "Production teams" }.freeze
  OPENS = %w[launch_page place nothing].freeze
  ICONS = %w[megaphone key calendar phone envelope bell person ticket star].freeze
  # The card on Home: a week unless its writer chooses otherwise.
  HOME_DAYS = [ 7, 14, 30 ].freeze
  MOST_HOME_DAYS = 365
  # In the words, this becomes the reader's own public profile address.
  ADDRESS = "{{their address}}"
  TAGS = %w[p div br strong b em i a ul ol li].freeze

  # Places in CocoScout a button can open, by name. Anywhere else is a web address.
  PLACES = {
    "my_profile" => [ "My Profile", :profile_path ],
    "calendar_sync" => [ "Sync my calendar", :my_calendar_sync_path ],
    "home" => [ "Home", :my_dashboard_path ],
    "account" => [ "Account settings", :account_path ],
    "app_page" => [ "The app page", :get_the_app_path ]
  }.freeze

  has_rich_text :body
  belongs_to :created_by, class_name: "User", optional: true
  has_many :views, class_name: "WhatsNewView", dependent: :delete_all

  normalizes :title, :button_text, :second_button_text, with: ->(value) { value.to_s.squish.presence || "" }
  normalizes :web_address, :second_web_address, with: ->(value) { value.to_s.strip.presence }

  validates :title, presence: { message: "Enter a title." }, length: { maximum: 120, message: "Enter a shorter title." }
  validates :audience, inclusion: { in: AUDIENCES.keys }
  validates :opens, inclusion: { in: OPENS }
  validates :icon, inclusion: { in: ICONS }
  validates :home_days, numericality: { only_integer: true, in: 1..MOST_HOME_DAYS, message: "Enter a number of days from 1 to #{MOST_HOME_DAYS}." }
  validate :opens_something_real, :second_button_is_whole

  scope :for_audience, ->(audience) { where(audience: audience) }
  scope :showing, -> { where(shows_at: ..Time.current) }
  scope :newest_first, -> { order(Arel.sql("whats_new_items.shows_at DESC NULLS FIRST"), id: :desc) }

  def draft? = shows_at.nil?
  def scheduled? = shows_at.present? && shows_at.future?
  def showing? = shows_at.present? && !shows_at.future?

  def page = (LaunchPage.find(launch_page) if opens == "launch_page")

  def opens_anything? = opens != "nothing"

  def second_button? = second_button_text.present?

  # Where the main button goes, and the second one: a path here, or a web address.
  def destination
    case opens
    when "launch_page" then (Rails.application.routes.url_helpers.launch_page_path(page) if page)
    when "place" then self.class.address_of(place, web_address)
    end
  end

  def second_destination = (self.class.address_of(second_place, second_web_address) if second_button?)

  def self.address_of(place, web_address)
    PLACES.key?(place) ? Rails.application.routes.url_helpers.public_send(PLACES.fetch(place).last) : web_address
  end

  # What superadmin's list says the button opens.
  def opens_words
    case opens
    when "launch_page" then "Launch page: #{page&.name || "none"}"
    when "place" then PLACES[place]&.first || web_address.to_s.sub(%r{\Ahttps?://(www\.)?}, "").truncate(40)
    else "Nothing"
    end
  end

  # The button's words; "See how it works" where none were written.
  def button_words = button_text.presence || "See how it works"

  def tile_icon = page&.icon || icon

  # When the card on Home comes down for everyone.
  def home_until = (shows_at + home_days.days if shows_at && on_home?)

  def on_home_now? = on_home? && showing? && home_until.future?

  # The words as one reader sees them, with their own address in them.
  def words(address: nil)
    html = body.body&.to_html.to_s
    html = html.gsub(ADDRESS, ERB::Util.h(address.presence || "cocoscout.com"))
    ActionController::Base.helpers.sanitize(html, tags: TAGS, attributes: %w[href])
  end

  private

  def opens_something_real
    errors.add(:launch_page, "Choose a launch page.") if opens == "launch_page" && page.nil?
    check_address(:web_address, place, web_address) if opens == "place"
  end

  def second_button_is_whole
    check_address(:second_web_address, second_place, second_web_address) if second_button?
  end

  def check_address(field, place, address)
    return if PLACES.key?(place)

    errors.add(field, "Enter a whole web address, such as https://example.com.") unless address.to_s.match?(%r{\Ahttps?://[^\s/]+\.[^\s]+\z}i) || address.to_s.match?(%r{\A/[^/\s]\S*\z})
  end
end
