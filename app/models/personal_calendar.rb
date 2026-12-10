# frozen_string_literal: true

# Sync my calendar (Tim, 2026-12-10): one person's CocoScout dates on their
# own calendar, two ways.
#
#   - Google Calendar, connected the way an organization connects its own
#     (Integration): CocoScout makes one calendar in the person's Google
#     account and keeps it (PersonalCalendarSync).
#   - A private link that Apple Calendar, Outlook, and any other calendar
#     can subscribe to (CalendarFeedsController).
#
# Both carry the dates MyCalendar lists, which is what Home's calendar
# draws, less whatever the person switched off here. The tokens live
# encrypted in credentials; every switch lives in settings.
class PersonalCalendar < ApplicationRecord
  STATUSES = %w[connected error disconnected].freeze

  # What the calendar is called wherever a person sees it: the one made in
  # their Google account, and the one their calendar app shows for the link
  # (Tim, 2026-12-10: "call it my Coco Scout calendar, not my Coco Scout dates").
  NAME = "My CocoScout calendar"

  # What goes on the calendar, each a switch: its name and the line under it.
  KINDS = {
    "show" => [ "Shows and events I'm in", "Cast, or signed up" ],
    "rehearsal" => [ "Rehearsals I'm in", nil ],
    "meeting" => [ "Meetings I'm in", nil ],
    "other" => [ "Other dates from my productions", "Even when I'm not in them" ],
    "course_student" => [ "Courses I'm taking", nil ],
    "course_instructor" => [ "Courses I'm teaching", nil ],
    "audition" => [ "Auditions", "Once my time is confirmed" ],
    "shift" => [ "Shifts I'm scheduled for", "Once the schedule has been finalized" ],
    "mic" => [ "Open mics I've saved", nil ]
  }.freeze
  # Everything Home shows is on until someone switches it off. Home hides
  # the other dates of a production until asked, and so does this.
  OFF_UNTIL_CHOSEN = %w[other].freeze
  # The dot beside each switch: the color Home's calendar gives that kind.
  KIND_COLORS = { "show" => "bg-pink-400", "rehearsal" => "bg-blue-400", "meeting" => "bg-green-400", "other" => "bg-gray-400",
                  "course_student" => "bg-purple-400", "course_instructor" => "bg-purple-400", "audition" => "bg-amber-400",
                  "shift" => "bg-teal-400", "mic" => "bg-pink-400" }.freeze

  # How each event reads, each a switch.
  TITLE_PARTS = {
    "role" => "My role in the title",
    "call_time" => "Call and show times in the title",
    "start_at_call" => "Start the block at call time"
  }.freeze

  # The notices that give a person a date of their own. An email carrying
  # one has a line at its foot offering Sync my calendar (layouts/mailer):
  # each mailer names its template in @template_key, and the unread-messages
  # email looks at the messages it lists, since cast and sign-up notices
  # arrive as messages. A canceled or removed date is not in the list.
  EMAIL_KEYS = %w[cast_notification casting_table_notification show_moved show_back_on show_new_place vacancy_invitation
                  sign_up_confirmation sign_up_slot_assigned sign_up_slot_changed audition_invitation audition_added_to_cast
                  course_registration_confirmed course_session_changed course_session_reminder
                  staff_shift_added staff_shift_changed staff_schedule_notification staff_schedule_changes
                  shift_claim_confirmed shift_moved shift_back_on shift_new_place shift_vacancy_invitation].freeze

  # A sync asked for this long ago and never run is asked for again.
  STALE_REQUEST = 10.minutes
  # A changed date reaches Google after this beat, so casting a whole show
  # makes one pass, not one per role.
  SETTLE = 15.seconds

  belongs_to :user
  has_many :events, class_name: "PersonalCalendarEvent", dependent: :delete_all

  encrypts :credentials

  validates :google_status, inclusion: { in: STATUSES }
  validates :feed_token, presence: true, uniqueness: true

  before_validation :make_feed_token, on: :create

  scope :on_google, -> { where(google_status: %w[connected error]) }

  # The person's calendar, made the first time they open Sync my calendar.
  def self.for(user)
    find_or_create_by!(user: user)
  rescue ActiveRecord::RecordNotUnique
    find_by!(user: user)
  end

  # Whether anyone at all has a Google calendar to keep: one small query,
  # asked before a changed show does any other work.
  def self.any_on_google? = on_google.exists?

  # Ask for these people's Google calendars to be brought up to date.
  def self.request_sync_for_users(user_ids)
    on_google.where(user_id: Array(user_ids).uniq).find_each(&:request_sync!)
  end

  def self.request_sync_for_people(person_ids)
    ids = Array(person_ids).compact.uniq
    return if ids.empty?

    request_sync_for_users(Person.where(id: ids).where.not(user_id: nil).distinct.pluck(:user_id))
  end

  # --- The switches ---------------------------------------------------------

  def kind?(kind)
    settings.fetch("kinds", {}).fetch(kind.to_s) { !OFF_UNTIL_CHOSEN.include?(kind.to_s) } != false
  end

  def title_part?(key) = settings.fetch("title", {}).fetch(key.to_s, true) != false

  # A profile or a group ("person_12", "group_3"): on until switched off, so
  # a group joined later is on the calendar without anyone coming back here.
  def entity?(key) = settings.fetch("entities", {}).fetch(key.to_s, true) != false

  # --- The dates ------------------------------------------------------------

  # What belongs on this person's calendar between two times, as
  # PersonalCalendarEntry: MyCalendar's list, less the kinds, profiles, and
  # groups switched off. A canceled date is never on it.
  def entries(from:, to:)
    mine = list(scope: "my_assignments", from: from, to: to)
    events = mine.events
    if kind?("other")
      keys = events.map { |event| event[:key] }.to_set
      events += list(scope: "all_shows", from: from, to: to).events.select { |event| event[:kind] == "other" && !keys.include?(event[:key]) }
    end
    events.select { |event| kind?(event[:kind]) && !canceled?(event) }
          .uniq { |event| event[:key] }
          .map { |event| PersonalCalendarEntry.new(self, event) }
  end

  # The profiles and groups there are to choose between.
  def choices = @choices ||= MyCalendar.new(user)

  # --- The private link -----------------------------------------------------

  def feed_path = Rails.application.routes.url_helpers.calendar_feed_path(token: feed_token, format: :ics)

  # A new link: the old one stops working at once.
  def new_feed_token!
    update!(feed_token: self.class.fresh_token, feed_read_at: nil)
  end

  def self.fresh_token = SecureRandom.urlsafe_base64(32)

  # --- Google ---------------------------------------------------------------

  def on_google? = google_status != "disconnected"
  def calendar_id = settings["calendar_id"].presence
  def calendar_name = settings["calendar_name"].presence
  def account_email = settings["account_email"].presence

  def tokens = credentials.present? ? JSON.parse(credentials) : {}

  def tokens=(hash)
    self.credentials = hash.to_json
  end

  def access_token = tokens["access_token"]
  def refresh_token = tokens["refresh_token"]
  def token_expires_at = tokens["expires_at"] && Time.zone.parse(tokens["expires_at"])

  def connect!(tokens:)
    update!(tokens: tokens, google_status: "connected", connected_at: Time.current, last_error: nil)
  end

  # The calendar stays in the person's Google account; CocoScout forgets it.
  def disconnect!
    events.delete_all
    update!(credentials: nil, google_status: "disconnected", last_error: nil, sync_requested_at: nil)
  end

  def record_success!
    update!(google_status: "connected", last_error: nil, last_synced_at: Time.current)
  end

  def record_error!(message)
    update!(google_status: "error", last_error: message.to_s.truncate(500))
  end

  # Bring the Google calendar up to date in a moment. Asked many times in
  # that moment, it still runs once: only the first ask queues the job.
  def request_sync!(force: false)
    return unless on_google?

    waiting = self.class.where(id: id).where("sync_requested_at IS NULL OR sync_requested_at < ?", STALE_REQUEST.ago)
    return unless force || waiting.update_all(sync_requested_at: Time.current) == 1

    PersonalCalendarSyncJob.set(wait: force ? 0 : SETTLE).perform_later(id, force: force)
  end

  private

  def make_feed_token
    self.feed_token ||= self.class.fresh_token
  end

  def list(scope:, from:, to:)
    MyCalendar.new(user, types: types, scope: scope, entities: entities, from: from, to: to)
  end

  # MyCalendar's types for the kinds that are on.
  def types
    wanted = []
    wanted << "show" if kind?("show") || kind?("other")
    wanted << "rehearsal" if kind?("rehearsal") || kind?("other")
    wanted << "meeting" if kind?("meeting") || kind?("other")
    wanted << "course" if kind?("course_student") || kind?("course_instructor")
    wanted.concat(%w[audition shift mic].select { |kind| kind?(kind) })
  end

  def entities = choices.default_entities.select { |key| entity?(key) }

  def canceled?(event)
    event[:canceled] || (event[:record].is_a?(Show) && event[:record].canceled?)
  end
end
