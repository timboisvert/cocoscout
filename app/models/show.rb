# frozen_string_literal: true

class Show < ApplicationRecord
  include HierarchicalStorageKey

  belongs_to :production
  belongs_to :location, optional: true
  belongs_to :event_linkage, optional: true
  # The spots in other shows' orders that hold this show (Role#guest_show)
  has_many :guest_spots, class_name: "Role", foreign_key: :guest_show_id, dependent: :destroy, inverse_of: :guest_show
  belongs_to :location_space, optional: true
  belongs_to :space_rental, optional: true
  # A date in a contractor's own production that follows one of another
  # organization's contract dates (ContractConnection, LinkedDates): its
  # time, place and whether it's on are that show's. (Not EventLinkage's
  # "linked", which groups shows of one production.)
  belongs_to :released_connection, class_name: "ContractConnection", optional: true
  belongs_to :linked_show, class_name: "Show", optional: true
  has_many :following_shows, class_name: "Show", foreign_key: :linked_show_id, inverse_of: :linked_show, dependent: :nullify
  # For course sessions (event_type "class"): the run (CourseOffering) this
  # session belongs to. Nil for non-course shows. Scopes CourseOffering#sessions.
  belongs_to :course_offering, optional: true
  # A course date's own instructors, in place of its run's (CourseInstructors).
  has_many :show_instructors, dependent: :destroy

  # A show may be referenced as the primary_show in an EventLinkage
  has_one :primary_event_linkage, class_name: "EventLinkage", foreign_key: :primary_show_id, dependent: :nullify

  include ContentNotes::Owner
  has_many :access_services, class_name: "ShowAccessService", dependent: :destroy
  accepts_nested_attributes_for :access_services, allow_destroy: true

  # Accessibility (accessibility plan §2): this date's labels, and the
  # production's content notes plus its own.
  def access_labels = access_services.map(&:label)
  def effective_content_note_words = ((production&.content_note_words || []) + content_note_words).uniq
  has_many :email_drafts, dependent: :nullify
  has_many :contract_payments, dependent: :nullify
  # Messages scoped to this show survive it — they're conversation history.
  has_many :messages, dependent: :nullify
  # Extra shows a merged staffing shift covers (the join rows die with the show).
  has_many :shift_shows, dependent: :destroy
  # Where this show differs from what its production needs (ShowServices).
  has_many :show_service_changes, dependent: :destroy
  has_many :show_person_role_assignments, dependent: :destroy

  # Polymorphic associations for cast members (people)
  has_many :cast_people, lambda {
    where(show_person_role_assignments: { assignable_type: "Person" })
  }, through: :show_person_role_assignments, source: :assignable, source_type: "Person"

  # Convenience methods for backward compatibility
  has_many :people, through: :show_person_role_assignments, source: :assignable, source_type: "Person"
  has_many :roles, through: :show_person_role_assignments

  # Show-specific roles (roles where show_id = this show's id)
  has_many :custom_roles, -> { where.not(show_id: nil) }, class_name: "Role", dependent: :destroy
  # The stretches of this date's running order, when it has more than one (OrderSegment).
  has_many :order_segments, dependent: :destroy

  include HasWideImage

  has_one_attached :poster, dependent: :purge_later do |attachable|
    # Posters display at 3:4 aspect ratio (Instagram portrait, 1080x1440 source).
    # resize_to_limit preserves the user's uploaded aspect; the CSS container
    # at the display site forces 3:4 via object-cover.
    attachable.variant :small, resize_to_limit: [ 300, 400 ], format: :jpeg, saver: { quality: 85 }, preprocessed: true
    # Big enough to lead a ticket page, shown whole (never cropped).
    attachable.variant :large, resize_to_limit: [ 1200, 1600 ], format: :jpeg, saver: { quality: 85 }
  end

  has_many :show_availabilities, dependent: :destroy
  has_many :available_people, through: :show_availabilities, source: :person

  has_many :role_vacancies, dependent: :destroy
  has_many :role_vacancy_shows, dependent: :destroy

  has_many :show_cast_notifications, dependent: :destroy

  # Casting tables
  has_many :casting_table_events, dependent: :destroy
  has_many :casting_table_draft_assignments, dependent: :destroy

  # Sign-up forms can be associated with specific shows
  has_many :sign_up_forms, dependent: :destroy
  has_many :sign_up_form_instances, dependent: :destroy
  has_many :sign_up_form_shows, dependent: :destroy

  # Payouts
  has_one :show_financials, dependent: :destroy
  # On sale through CocoScout Ticketing. A draft goes with its show; one with
  # orders refuses (the show gets cancelled and refunded instead).
  # This date's own answer to the Tickets question (TicketLink): nil uses
  # the production's; "cocoscout" is sold on CocoScout though the
  # production's event types leave it out (a rehearsal sold once); "elsewhere"
  # points at tickets_url; "none" means no tickets, sold nowhere.
  TICKETS_MODES = %w[cocoscout elsewhere none].freeze
  validates :tickets_mode, inclusion: { in: TICKETS_MODES }, allow_nil: true
  validates :tickets_url, format: { with: %r{\Ahttps?://\S+\z}, message: "must start with http:// or https://" }, allow_blank: true

  def tickets_override?
    tickets_mode.present?
  end
  has_one :ticket_listing, dependent: :destroy
  # Its own items from the organization's list of visual assets (ShowAssets).
  has_many :show_assets, dependent: :destroy
  # This date's own words, where they differ from its production's (Tim,
  # 2026-12-01: "Yes, on the show"): the one line under its name, and how it
  # is described. Set on its Settings → Basic Information, the way a
  # production's are; #effective_tagline and #effective_description are what
  # the date goes by.
  has_rich_text :description
  validates :tagline, length: { maximum: 150 }
  before_validation { self.tagline = tagline.to_s.squish.presence }
  # A date picked by hand for its production's ticketing (every contracted
  # night selling on CocoScout is one): the pick goes with the show.
  has_many :production_ticketing_shows, dependent: :delete_all

  # Why destroy! refused, in words: the show's own errors, or its ticket
  # listing's (a payment that went through, a pass that includes it).
  def destroy_refusal_message
    listing_errors = association(:ticket_listing).loaded? ? ticket_listing&.errors&.full_messages.to_a : []
    (errors.full_messages + listing_errors).uniq.to_sentence
  end
  has_one :show_payout, dependent: :destroy
  has_many :production_expense_allocations, dependent: :destroy

  # Attendance tracking
  has_many :show_attendance_records, dependent: :destroy

  # Advances
  has_many :person_advances, dependent: :destroy
  has_many :show_advance_waivers, dependent: :destroy

  # Linkage roles
  enum :linkage_role, { sibling: "sibling", child: "child" }, prefix: :linkage

  # Casting source determines how performers are assigned to this show
  # nil means "inherit from production"
  # Talent pool now includes click-to-add functionality (formerly hybrid behavior)
  enum :casting_source, {
    talent_pool: "talent_pool",   # Traditional casting from production members (with click-to-add)
    sign_up: "sign_up",           # Self-service registration via sign-up forms
    manual: "manual"              # Admin manually adds names/emails
  }, default: nil, prefix: :casting

  # Casting mode (roles vs acts) is a production-level choice that a show may
  # override for one night (a variety night inside a play's run, or a scripted
  # evening inside a showcase). nil means "inherit from production".
  validates :casting_mode, inclusion: { in: Production.casting_modes.keys }, allow_nil: true

  # Empty string from a form select/JSON means "inherit", never a mode.
  def casting_mode=(value)
    super(value.presence)
  end

  # The mode this show is actually cast in: its own override, else the production's.
  def effective_casting_mode
    casting_mode.presence || production&.casting_mode || "role_based"
  end

  # The organization's other shows on during this one, contracted or a
  # production's own, that are not already in its order: what can go in a
  # spot kept for a show.
  def shows_on_during
    from = date_and_time
    upto = ends_at || from + 3.hours
    placed = available_roles.filter_map(&:guest_show_id)
    Show.joins(:production).where(productions: { organization_id: production.organization_id }).where(canceled: false)
        .where(date_and_time: (from - 30.minutes)..upto).where.not(id: [ id, *placed ]).includes(:production, space_rental: :contract).order(:date_and_time).to_a
  end

  # Whether each act has a time of its own, on a date whose order is one
  # stretch. A date in segments answers segment by segment
  # (OrderSegment#own_times?, Role#timed?). Only a date cast by acts has a
  # running order.
  def order_by_times?
    act_based? && self[:order_by_times] == true
  end

  def segmented? = order_segments.any?

  # Whether any act on this date has a time of its own.
  def any_times? = act_based? && (segmented? ? order_segments.any?(&:own_times?) : order_by_times?)

  # Anyone cast can be given a call time of their own on the cast page;
  # whoever has none has the show's. It was a setting of the production and
  # the date until Tim took it out (2026-12-18: "get rid of the setting for
  # call times. Put that at the individual level on the show"). The two
  # own_call_times columns stay, unread.
  def own_call_times? = true

  def act_based?
    effective_casting_mode == "act_based"
  end

  def role_based?
    !act_based?
  end

  # Does this show override the production's casting style?
  def uses_custom_casting_mode?
    casting_mode.present?
  end

  # Returns the effective casting source (inheriting from production if not overridden)
  def effective_casting_source
    casting_source || production&.casting_source || "talent_pool"
  end

  # Check if this show uses a custom casting source (overriding production default)
  def uses_custom_casting_source?
    casting_source.present?
  end

  # Event types are defined in config/event_types.yml
  enum :event_type, EventTypes.enum_hash

  # Per-occurrence status for open_mic shows surfaced by the public Mics
  # Finder. Default nil so every other event type is unaffected. Declared
  # with an explicit `attribute` type so Rails 8.1 doesn't complain about
  # the enum during eager-load / stale schema cache windows.
  attribute :mic_status, :integer
  enum :mic_status, {
    scheduled: 0,
    running_as_planned: 1,
    cancelled: 2,
    online_only: 3,
    extra_spots: 4
  }, prefix: :mic

  # Check if this event type typically generates revenue (shows, classes, workshops)
  # This can be overridden by the non_revenue_override flag on ShowFinancials
  def revenue_event?
    # If marked as non-revenue override, it's not a revenue event
    return false if show_financials&.non_revenue_override?

    EventTypes.revenue_event_default(event_type)
  end

  validates :event_type, presence: true
  validates :date_and_time, presence: true
  validate :poster_content_type
  validate :location_or_online_required
  validate :location_in_production_organization, if: :will_save_change_to_location_id?
  validate :within_free_event_limit, on: :create
  # A contract's date is edited here too (Shows & Events), so its time has
  # to stay inside the slot the contract booked, and the booking's event
  # time follows it: the contract and the show never say two times (Tim,
  # 2026-10-18: a show at 8:00 on every manage page, 7:30 on its ticket page).
  validate :inside_booked_slot, if: -> { space_rental && will_save_change_to_date_and_time? }
  after_update :keep_booking_in_step, if: -> { space_rental && saved_change_to_date_and_time? }

  # Cache invalidation - invalidate production dashboard when show changes
  after_commit :invalidate_production_caches
  include KeptOnGoogleCalendar
  # The same change reaches the Google calendars of the people in it (Sync
  # my calendar), when it is one a calendar shows.
  include KeptOnPersonalCalendars
  PERSONAL_CALENDAR_COLUMNS = %w[date_and_time duration_minutes canceled location_id location_space_id secondary_name
                                 event_type is_online call_time call_time_enabled production_id course_offering_id space_rental_id].freeze

  # Contract payment sync - update revenue-share contract payments when show or its financials change
  after_commit :sync_contract_payments, on: [ :create, :update ]
  after_destroy :sync_contract_payments

  # Sign-up form instance management
  after_commit :create_sign_up_form_instances, on: :create
  after_commit :sync_sign_up_form_instances_on_cancel, on: :update, if: :saved_change_to_canceled?

  # The organization's servers hear when a date moves or is canceled
  # (Webhooks, the API).
  API_CHANGE_FIELDS = %w[date_and_time duration_minutes location_id location_space_id secondary_name is_online tagline].freeze
  # The date's own poster put on or replaced counts as a change: the
  # organization's website shows it (Tim, 2026-11-30: "changing a show image
  # should fire a webhook"). Taken off: #publish_poster_change.
  before_save { @poster_changed = attachment_changes.key?("poster") }
  # The description is its own record, saved after this one, so whether this
  # save changes it is asked here, while it still knows (as Production does).
  before_save { @description_changed = association(:rich_text_description).loaded? && rich_text_description&.changed? || false }
  after_commit :publish_api_change, on: :update
  after_commit :sync_sign_up_form_instances_on_date_change, on: :update, if: :saved_change_to_date_and_time?
  before_destroy :cleanup_sign_up_form_instances

  # Ticketing: a show that moves takes its online-sales cutoff with it, and a
  # new show of a production with ticketing set up goes on sale if it's due.
  after_commit :move_ticket_sales_with_show, on: :update, if: :saved_change_to_date_and_time?
  # A new location or room: each ticket's pass in a wallet says so (a new
  # time or a cancel reaches them through ShowChanges).
  after_commit -> { WalletPasses.show_changed!(self, notice: "moved") }, on: :update,
               if: -> { saved_change_to_location_id? || saved_change_to_location_space_id? }
  after_commit :open_ticket_sales_if_due, on: :create

  # Nullify primary_show_id references before destruction to avoid FK constraint errors
  before_destroy :nullify_primary_show_references

  # Canceled, taken away or moved: who it touches is recorded, so they can be
  # told (ShowChanges; docs/show_change_notices_plan.md). Removal is read
  # first, before the cast assignments go with the show.
  before_destroy :record_show_removal, prepend: true
  after_update :record_show_change, if: -> { saved_change_to_canceled? || saved_change_to_date_and_time? }

  # A date that follows a contract date can't be moved, relocated, canceled
  # or removed from here: that's the other organization's to do, and this
  # one follows (LinkedDates sets following_contract while it does).
  attr_accessor :following_contract
  validate :follows_its_contract_date, on: :update, if: :follows_contract?
  before_destroy :keep_a_followed_date, prepend: true
  # Dates in other organizations that follow this one keep in step with it.
  before_destroy :remember_following_shows, prepend: true
  after_commit :keep_following_shows_in_step, on: %i[create update destroy]

  # A contractor's request about this date closes itself when the date comes
  # to say what they asked, or stops applying (ContractDateRequests). After
  # the commit, so a change that's rolled back (an amendment's preview)
  # answers nobody.
  before_destroy :remember_date_request_contracts
  after_commit :settle_contract_date_requests, on: %i[create update destroy]

  # Clear assignments when toggling custom roles (unless migration is handling it)
  attr_accessor :skip_assignment_clear_on_role_toggle
  before_save :clear_assignments_on_custom_roles_toggle, if: :should_clear_assignments_on_toggle?
  # A show still carrying its suggested name follows its own kind: switch a
  # rehearsal to a show and "Improv Jam Rehearsal" becomes "Improv Jam Show".
  # A name somebody actually typed is left alone.
  before_save :follow_suggested_name_on_event_type_change,
              if: -> { event_type_changed? && secondary_name.present? }
  # Act-based shows own their running order from birth: copy the production's
  # default lineup at creation, then diverge freely. Editing the default never
  # touches existing shows.
  after_create :materialize_running_order!, if: :should_materialize_running_order?
  # A date added to a production cast for its whole run starts with that cast
  after_create -> { WholeRun.new(production).join(self) }, if: -> { production&.cast_for_run? }

  # Set default attendance_enabled based on event type
  before_validation :set_attendance_enabled_default, on: :create

  # A new date's casting follows its production and its kind
  # (Show.casting_default_for), whoever makes it: the add-a-date wizard, a
  # contract, a course, a date that arrives from a connected contract. A
  # caller that passes casting_enabled itself (the wizard's tick box) wins.
  before_validation :set_casting_enabled_default, on: :create

  # A room only makes sense within its own location — drop it if the location
  # changed (or was cleared, e.g. when the show went online)
  before_validation :clear_mismatched_location_space
  # "To be announced" lasts until there is a place, or it's online.
  before_validation { self.place_to_be_announced = false if place_to_be_announced? && (location_id.present? || location.present? || is_online? || follows_contract?) }
  # A new show with a location but no room lands in the location's room when
  # it has one. Where it has several, no room is "Entire venue": the date
  # takes every room, and stays that way (Tim, 2026-12-10: "definitely keep
  # it meaning the entire venue").
  before_validation :default_room, on: :create

  # Scope to find all shows in a recurrence group
  scope :in_recurrence_group, ->(group_id) { where(recurrence_group_id: group_id) }

  # Scope to find upcoming shows (today or future)
  scope :upcoming, -> { where("date_and_time >= ?", Time.current.beginning_of_day) }

  # Dates whose money is this organization's to enter. A date that follows
  # another organization's contract (linked_show) is sold and settled by that
  # organization, so it is left out, unless this organization sells its own
  # tickets for the date or has entered numbers for it. Settle up and "Needs
  # financials" read through this (Tim, 2026-12-04: The Holly Problem was
  # told "1 day to settle up" for a date Stars & Garters sells).
  scope :with_money_of_its_own, -> {
    where("shows.linked_show_id IS NULL " \
          "OR EXISTS (SELECT 1 FROM ticket_listings own_listings WHERE own_listings.show_id = shows.id) " \
          "OR EXISTS (SELECT 1 FROM show_financials own_financials WHERE own_financials.show_id = shows.id)")
  }

  # The same question of one loaded show.
  def money_of_its_own? = !follows_contract? || ticket_listing.present? || show_financials.present?

  # Check if this show is part of a recurring series
  def recurring?
    recurrence_group_id.present?
  end

  # Get all shows in the same recurrence group
  def recurrence_siblings
    return Show.none unless recurring?

    Show.in_recurrence_group(recurrence_group_id).where.not(id: id)
  end

  # Get all shows in the recurrence group including self
  def recurrence_group
    return Show.none unless recurring?

    Show.in_recurrence_group(recurrence_group_id)
  end

  # Event Linkage methods

  # Check if this show is linked to other shows
  def linked?
    event_linkage_id.present?
  end

  # Whether this date keeps one cast with the dates it is linked to
  # (LinkedCastSync): its own answer, else its production's.
  def syncs_linked_casting?
    sync_linked_casting.nil? ? production.sync_linked_casting? : sync_linked_casting
  end

  # Get all other shows in the same linkage (excluding self)
  def linked_shows
    return Show.none unless linked?

    event_linkage.shows.where.not(id: id).order(:date_and_time)
  end

  # Determine if this show should be visible on the production's public profile
  # Cascade: individual show override > production event type override > global event type default
  def public_profile_visible?
    # If show has explicit override, use it
    return public_profile_visible unless public_profile_visible.nil?

    # Otherwise, check production's event type override
    production.event_type_publicly_visible?(event_type)
  end

  # Check if this show is in the past
  def past?
    date_and_time < Time.current
  end

  # Duration helpers
  DEFAULT_DURATION_MINUTES = 120

  # When it ends: the show's own time plus its duration, the booking's event
  # length when it has none of its own, else two hours. Always from
  # date_and_time, never the booking's clock: one start time everywhere.
  def ends_at
    return nil unless date_and_time

    minutes = duration_minutes.presence || space_rental&.effective_duration_minutes || DEFAULT_DURATION_MINUTES
    date_and_time + minutes.minutes
  end

  # Duration in hours (for display purposes)
  def duration_hours
    if duration_minutes.present?
      duration_minutes / 60.0
    elsif space_rental.present?
      ((space_rental.effective_event_ends_at - space_rental.effective_event_starts_at) / 60).to_f / 60.0
    else
      DEFAULT_DURATION_MINUTES / 60.0
    end
  end

  # "7:00 PM – 9:00 PM", or just "7:00 PM" with no duration and no booking.
  # The show's own time, the same one its ticket page, calendar and cast
  # read; it used to lead with the contract booking's event time, so a
  # show whose time had drifted from its booking said one time here and
  # another to buyers (Tim, 2026-10-18).
  def time_range_display
    return nil unless date_and_time

    start_str = date_and_time.strftime("%-I:%M %p")
    return start_str unless duration_minutes.present? || space_rental.present?

    "#{start_str} – #{ends_at.strftime('%-I:%M %p')}"
  end

  # Show-specific staffing roles this show has opted out of (the coverage
  # assistant won't flag them). Stored as a jsonb id list, toggled per role
  # from the scheduling page's show panel.
  def staffing_coverage_exempt_role_ids
    Array(self[:staffing_coverage_exempt_role_ids]).map(&:to_i)
  end

  # What we'd call an event of this kind if nobody named it: the production's
  # name plus what kind of night it is. A third-party production usually carries
  # a name of its own, so it takes no suffix. This is what the create and edit
  # forms pre-fill Show Name with — the name is a thing somebody chose and
  # stored, not a string re-derived on every screen.
  def self.suggested_name(production_name:, event_type:, third_party: false)
    return "Show" if production_name.blank?
    return production_name if third_party || event_type.blank?

    "#{production_name} #{event_type.titleize}"
  end

  def suggested_name
    self.class.suggested_name(production_name: production&.name, event_type: event_type,
                              third_party: production&.type_third_party? || false)
  end

  # The show's name. Shows created (or edited) since events got named up front
  # carry their own; older ones fall back to the suggestion.
  def display_name
    secondary_name.presence || suggested_name
  end

  # The name as an ADDITION to the production name, for screens that have
  # already said "Improv Jam" and are deciding whether to put anything
  # underneath. Nil while the show is just carrying its suggested name, since
  # "Improv Jam Show" under "Improv Jam" tells nobody anything.
  def name_subtitle
    return nil if secondary_name.blank?

    secondary_name.strip == suggested_name ? nil : secondary_name
  end

  # Display name with date for select dropdowns
  def name_with_date
    "#{display_name} - #{date_and_time&.strftime('%b %-d, %Y at %-I:%M %p')}"
  end

  # Check if casting has been finalized for this show
  def casting_finalized?
    casting_finalized_at.present?
  end

  # Reopen casting for this show (clears finalization date)
  def reopen_casting!
    update!(casting_finalized_at: nil)
  end

  # Finalize casting and record the timestamp
  def finalize_casting!
    update!(casting_finalized_at: Time.current)
  end

  # Check if show is fully cast (all role slots have assignments)
  def fully_cast?
    progress = casting_progress
    progress[:total] == progress[:filled]
  end

  # Returns casting progress for this show. A spot kept for a show is one
  # spot, open until a show is chosen for it: it's stored as a break, like an
  # intermission, and was left out, so a date with its show still to choose
  # said "11 of 11 cast" (Tim, 2026-12-20).
  def casting_progress
    roles = available_roles.to_a
    total_slots = roles.reject(&:break?).sum(&:quantity) + roles.count(&:show_spot?)
    filled_slots = show_person_role_assignments.count + roles.count(&:guest_show?)
    {
      total: total_slots,
      filled: filled_slots,
      percentage: total_slots > 0 ? (filled_slots.to_f / total_slots * 100).round : 0
    }
  end

  # Get assignables that were previously notified as cast but are no longer in current cast
  def removed_cast_members
    # Get all assignables from previous cast notifications
    previously_notified = show_cast_notifications.cast_notifications
                                                  .pluck(:assignable_type, :assignable_id)
                                                  .map { |type, id| [ type, id ] }
                                                  .to_set

    # Get current cast assignments
    current_cast = show_person_role_assignments
                     .pluck(:assignable_type, :assignable_id)
                     .map { |type, id| [ type, id ] }
                     .to_set

    # Find who was previously notified but is no longer in current cast
    removed = previously_notified - current_cast

    # Load the actual assignable objects
    removed.map do |type, id|
      type.constantize.find_by(id: id)
    end.compact
  end

  # Set of [assignable_type, assignable_id, role_id] that have been notified as
  # cast for this show. Role-aware: someone re-added to a NEW act after being
  # notified shows "not notified" for that act, even though an older
  # notification exists for a different one.
  def notified_assignable_keys
    show_cast_notifications.cast_notifications
                           .pluck(:assignable_type, :assignable_id, :role_id)
                           .to_set
  end

  # Current assignments whose exact spot hasn't been announced. Role-aware: a
  # notified performer who gains ANOTHER act needs notifying about it, so the
  # match is per (assignable, role), not per person.
  def unnotified_cast_members
    already_notified = show_cast_notifications.cast_notifications
                                              .pluck(:assignable_type, :assignable_id, :role_id)
                                              .to_set

    show_person_role_assignments.reject do |assignment|
      already_notified.include?([ assignment.assignable_type, assignment.assignable_id, assignment.role_id ])
    end
  end

  # The picture a ticket page leads with, in Tim's order (2026-10-01): this
  # show's wide image, this show's poster, the production's wide image, then
  # the production's primary poster. Nil when there's none. Shown whole, at its
  # own shape.
  #
  # A show the contractor runs in an organization of their own, sold here
  # under a connected contract, puts the contractor's production's images
  # ahead of this production's (LinkedArt): owner :partner, with its name.
  PageImage = Data.define(:attachment, :kind, :owner, :from) do
    def initialize(attachment:, kind:, owner:, from: nil) = super
    def wide? = kind == :wide
    def own? = owner == :show
    def partner? = owner == :partner
  end

  def ticket_page_image
    # The show's own image settles it, before anything else is looked up.
    own = [ [ wide_image, :wide ], [ poster, :poster ] ].find { |attachment, _| attachment&.attached? }
    return PageImage.new(attachment: own[0], kind: own[1], owner: :show) if own

    poster_record = production&.primary_poster
    partner = LinkedArt.source_for_show(self)
    candidates = [
      [ partner&.wide_image, :wide, :partner ],
      [ partner&.primary_poster&.image, :poster, :partner ],
      [ production&.wide_image, :wide, :production ],
      [ poster_record&.image, :poster, :production ]
    ]
    found = candidates.find { |attachment, _, _| attachment&.attached? }
    found && PageImage.new(attachment: found[0], kind: found[1], owner: found[2], from: (partner.organization.name if found[2] == :partner))
  end

  # A list row's picture (shared/wide_thumb): this show's wide image, or the
  # production's. Wide ones only, never a poster (Tim, 2026-10-16); nil when
  # there's neither, and the row draws the name's two letters in the box.
  def wide_image_for_rows
    return safe_wide_image_variant(:small) if wide_image.attached?

    production&.wide_image&.attached? ? production.safe_wide_image_variant(:small) : nil
  end

  # The words this date goes by: its own where it has them, else the ones
  # above it. For the tagline that is the production's. For the description
  # it is the production's ticketing description, then the contractor's own
  # production's when the date is theirs and sold here under a connected
  # contract (LinkedArt), then the production's.
  def effective_tagline
    tagline.presence || production&.tagline.presence
  end

  def effective_description
    description.presence || production&.production_ticketing&.description.presence ||
      LinkedArt.source_for_show(self)&.description.presence || production&.description.presence
  end

  # show.changed for a poster that was taken off. Purging one saves nothing on
  # the show, so whoever purges it says so (ShowAssets#remove!).
  def publish_poster_change
    @poster_changed = true
    publish_api_change
  end

  def safe_poster_variant(variant_name)
    return nil unless poster.attached?

    poster.variant(variant_name)
  rescue ActiveStorage::InvariableError, ActiveStorage::FileNotFoundError => e
    Rails.logger.error("Failed to generate variant for show #{id} poster: #{e.message}")
    nil
  end

  # ETag for HTTP caching on public show page
  def public_show_etag
    Digest::MD5.hexdigest([
      id,
      updated_at.to_i,
      production.updated_at.to_i,
      location&.updated_at&.to_i
    ].compact.join("-"))
  end

  # ---- Act-based lineup ---------------------------------------------------

  # The cast, one entry per payee, for pay: people once each, plus
  # guest assignments. In an act-based production a guest holding two acts is
  # one payee (their first assignment stands in for them); in a role-based one
  # each guest slot is its own payee, as before.
  def pay_cast_assignments
    assignments = show_person_role_assignments.includes(:assignable, :role).to_a
    assignments = assignments.sort_by { |a| [ a.role&.position || 0, a.id ] }
    people = assignments.reject(&:guest?).map(&:assignable).compact.uniq
    guests = assignments.select(&:guest?)
    guests = guests.uniq(&:guest_identity) if act_based?
    { people: people, guests: guests }
  end

  # How many acts each payee holds on this show, keyed by ShowPayout.act_key
  # (the same key the payout's act_counts uses). Breaks and show roles aren't
  # acts. Guests collapse by identity onto the key of their first assignment.
  def lineup_act_counts
    counts = Hash.new(0)
    each_pay_assignment do |key, assignment|
      counts[key] += 1 if assignment.role&.act?(show: self)
    end
    counts
  end

  # The show roles each payee holds on this show — the standing roles cast
  # alongside an act-based lineup (MC, Stage Kitten), keyed like
  # lineup_act_counts: { "Person_12" => ["MC"] }. A payout calculation prices
  # these by name.
  def show_role_names_by_payee
    names = {}
    each_pay_assignment do |key, assignment|
      role = assignment.role
      next unless role&.standing?

      list = (names[key] ||= [])
      list << role.name unless list.include?(role.name)
    end
    names
  end

  # Walks the cast in running order, yielding each assignment with its payee
  # key. A guest's key is fixed by their FIRST assignment whatever its role —
  # the same rule pay_cast_assignments uses to pick the assignment that stands
  # in for them — so an MC who also dances stays one payee.
  def each_pay_assignment
    guest_keys = {}
    assignments = show_person_role_assignments.includes(:assignable, :role).to_a
    assignments.sort_by { |a| [ a.role&.position || 0, a.id ] }.each do |a|
      key = if a.guest?
        guest_keys[a.guest_identity] ||= ShowPayout.act_key(a)
      elsif a.assignable
        ShowPayout.act_key(a.assignable)
      end
      yield key, a if key
    end
  end
  private :each_pay_assignment

  # Returns the roles available for this show.
  # If use_custom_roles is true, returns show-specific roles.
  # Otherwise, returns the production's roles.
  def available_roles
    if use_custom_roles?
      custom_roles
    else
      production.roles.production_roles
    end
  end

  # Get all confirmed sign-up registrations for this show
  # Returns registrations with person and slot preloaded
  def sign_up_registrations
    SignUpRegistration
      .joins(sign_up_slot: :sign_up_form_instance)
      .where(sign_up_form_instances: { show_id: id })
      .where(status: %w[confirmed waitlisted])
      .includes(:person, sign_up_slot: { sign_up_form_instance: :sign_up_form })
      .order(:position)
  end

  # Find or create the system-managed Attendees role for signup-based casting
  def attendees_role
    return nil unless signup_based_casting?
    custom_roles.find_by(system_managed: true, system_role_type: "attendees")
  end

  # Sync attendees from sign-up form registrations
  def sync_attendees_from_signups!
    return 0 unless signup_based_casting?

    # Ensure we have the attendees role
    role = attendees_role || create_attendees_role!

    # Get all confirmed registrations from sign-up form instances for this show
    registrations = SignUpRegistration.joins(sign_up_slot: :sign_up_form_instance)
                                       .where(sign_up_form_instances: { show_id: id })
                                       .where(status: %w[confirmed waitlisted])
                                       .includes(:person)

    # Get current assignment person IDs
    current_person_ids = show_person_role_assignments.where(role: role).pluck(:assignable_id)
    registration_person_ids = registrations.map(&:person_id).uniq

    # Remove assignments for people who are no longer registered
    show_person_role_assignments.where(role: role)
                                 .where.not(assignable_id: registration_person_ids)
                                 .destroy_all

    # Add assignments for new registrations
    new_person_ids = registration_person_ids - current_person_ids
    new_person_ids.each do |person_id|
      show_person_role_assignments.create!(
        role: role,
        assignable_type: "Person",
        assignable_id: person_id
      )
    end

    # Update role quantity to match sign-up form capacity
    update_attendees_role_quantity!

    # Return the count of synced registrations
    registration_person_ids.count
  end

  # Enable signup-based casting
  def enable_signup_based_casting!
    return { success: true, synced_count: 0, message: "Already enabled" } if signup_based_casting?

    begin
      # Must use custom roles for signup-based casting
      self.use_custom_roles = true unless use_custom_roles?
      self.signup_based_casting = true
      save!(validate: false) # Skip validation as we're just updating flags

      create_attendees_role!
      synced_count = sync_attendees_from_signups!

      { success: true, synced_count: synced_count || 0 }
    rescue => e
      Rails.logger.error("Failed to enable signup-based casting: #{e.message}")
      { success: false, error: e.message }
    end
  end

  # Disable signup-based casting
  def disable_signup_based_casting!
    return { success: true, message: "Already disabled" } unless signup_based_casting?

    begin
      # Remove the attendees role and its assignments
      if attendees_role.present?
        attendees_role.destroy!
      end

      self.signup_based_casting = false
      save!(validate: false) # Skip validation as we're just updating flags

      { success: true }
    rescue => e
      Rails.logger.error("Failed to disable signup-based casting: #{e.message}")
      { success: false, error: e.message }
    end
  end

  # THE one place that decides whether a new date starts with casting on
  # (Tim, 2026-11-18): off when people aren't cast in the production
  # (Production#casts_people); otherwise the production's own choice of
  # which dates are cast (Production#casting_event_types: all performances,
  # only some kinds of events, or only picked dates, which start off). like:
  # a date it's a copy of (the next date of a series, a duplicate), whose
  # own setting it keeps while people are cast in the production. With no
  # production to ask, what its kind starts with (config/event_types.yml).
  def self.casting_default_for(production, event_type, like: nil)
    return EventTypes.casting_enabled_default(event_type.presence || "show") unless production
    return false unless production.casts_people?
    return like.casting_enabled? if like

    production.casts_event_type?(event_type)
  end

  # Attendance tracking helpers
  def attendance_enabled_default?
    # Check production default first, then fall back to event type
    return production.default_attendance_enabled if production&.default_attendance_enabled?
    %w[class workshop open_mic].include?(event_type)
  end

  # Get or initialize attendance records for all cast members
  # Returns array of { assignment:, record:, person: } hashes
  def attendance_records_for_all_cast
    records = []

    # Add cast members (show_person_role_assignments)
    show_person_role_assignments.includes(:role).each do |assignment|
      record = show_attendance_records.find_or_initialize_by(show_person_role_assignment: assignment)
      records << {
        assignment: assignment,
        record: record,
        person: assignment.person,
        type: "cast"
      }
    end

    # Add sign-up registrations (attendees)
    sign_up_registrations.includes(:person).each do |registration|
      person = registration.person
      sign_up_form = registration.sign_up_form_instance&.sign_up_form
      # Create a pseudo-assignment object for sign-up registrations
      pseudo_assignment = Struct.new(:id, :role, :person).new(
        "signup_#{registration.id}",
        Struct.new(:name).new(sign_up_form&.name || "Sign-up"),
        person
      )

      # Find or initialize attendance record for this sign-up
      record = show_attendance_records.find_or_initialize_by(sign_up_registration: registration)

      records << {
        assignment: pseudo_assignment,
        record: record,
        person: person,
        registration_id: registration.id,
        type: "signup"
      }
    end

    # Add walk-ins (attendance records with person_id but no assignment or registration)
    show_attendance_records.includes(:person).where.not(person_id: nil).each do |walkin_record|
      person = walkin_record.person
      # Create a pseudo-assignment object for walk-ins
      pseudo_assignment = Struct.new(:id, :role, :person).new(
        "walkin_#{walkin_record.id}",
        Struct.new(:name).new("Walk-in"),
        person
      )

      records << {
        assignment: pseudo_assignment,
        record: walkin_record,
        person: person,
        type: "walkin"
      }
    end

    records
  end

  # Calculate attendance summary
  def attendance_summary
    records = show_attendance_records
    walkins_count = records.where.not(person_id: nil).count
    total_people = show_person_role_assignments.count + sign_up_registrations.count + walkins_count
    {
      total: total_people,
      present: records.present.count,
      absent: records.absent.count,
      excused: records.excused.count,
      unknown: total_people - records.count + records.unknown.count
    }
  end

  def google_calendar_organization_id = production&.organization_id

  def personal_calendar_whose = { production_id: production_id }

  def personal_calendar_change?
    destroyed? || previously_new_record? || (saved_changes.keys & PERSONAL_CALENDAR_COLUMNS).any?
  end

  private

  def inside_booked_slot
    return if date_and_time.nil? || date_and_time.between?(space_rental.starts_at, space_rental.ends_at)

    errors.add(:date_and_time, "is outside the #{space_rental.starts_at.strftime('%-l:%M %p')} to " \
                               "#{space_rental.ends_at.strftime('%-l:%M %p')} the contract booked for this date. " \
                               "To move the date itself, use Change time on the contract.")
  end

  # The booking's event time follows the show's, when the show is the only
  # one in the slot (several shows in one booking keep their own clocks).
  def keep_booking_in_step
    return if space_rental.shows.where.not(id: id).exists?
    return if space_rental.effective_event_starts_at == date_and_time && space_rental.effective_event_ends_at == ends_at

    space_rental.update!(event_starts_at: date_and_time, event_ends_at: ends_at)
  end

  # Online sales close relative to the show (at showtime, or before it), so
  # when the show moves the cutoff moves by the same amount — and so does the
  # opening of a date following its production's "N days before" rule.
  def move_ticket_sales_with_show
    before, after = saved_change_to_date_and_time
    listing = ticket_listing
    return unless before && after && listing

    shift = after - before
    # A date on its production's rule ("opens 30 days before") is worked out
    # again from the rule, so the clock change can't push it an hour off; a
    # time someone set by hand moves by the same amount as the show.
    rule = production&.production_ticketing if listing.inherits_tiers
    changes = {}
    if listing.off_sale_at
      changes[:off_sale_at] = rule && listing.off_sale_at == rule.off_sale_at_for(before) ? rule.off_sale_at_for(after) : listing.off_sale_at + shift
    end
    if listing.on_sale_at && listing.inherits_tiers
      changes[:on_sale_at] = rule && listing.on_sale_at == rule.on_sale_at_for(before) ? rule.on_sale_at_for(after) : listing.on_sale_at + shift
    end
    listing.update_columns(changes.merge(updated_at: Time.current)) if changes.any?
  end

  def open_ticket_sales_if_due
    production_ticketing = production&.production_ticketing
    ProductionTicketingDatesJob.perform_later(production_ticketing.id) if production_ticketing&.enabled?
  end

  def set_attendance_enabled_default
    return if attendance_enabled.present? # Don't override if explicitly set
    self.attendance_enabled = attendance_enabled_default?
  end

  def default_room
    return if location.nil? || location_space_id.present? || is_online
    return if location.several_rooms?

    self.location_space = location.default_room
  end

  # The column's own default is true, so "nobody said" can't be read from the
  # value: casting_enabled_came_from_user? is true only when a caller
  # assigned it.
  def set_casting_enabled_default
    return if casting_enabled_came_from_user? && !casting_enabled.nil?

    self.casting_enabled = Show.casting_default_for(production, event_type)
  end

  def clear_mismatched_location_space
    return if location_space_id.blank?
    self.location_space_id = nil if location_id.blank? || location_space&.location_id != location_id
  end

  def create_attendees_role!
    # Determine capacity from sign-up form
    form_instance = sign_up_form_instances.first
    capacity = form_instance&.sign_up_form&.capacity || 20

    custom_roles.create!(
      name: "Attendees",
      position: custom_roles.maximum(:position).to_i + 1,
      quantity: capacity,
      category: "performing",
      restricted: false,
      production: production,
      system_managed: true,
      system_role_type: "attendees"
    )
  end

  def update_attendees_role_quantity!
    return unless attendees_role

    form_instance = sign_up_form_instances.first
    capacity = form_instance&.sign_up_form&.capacity || 20

    attendees_role.update!(quantity: capacity) if attendees_role.quantity != capacity
  end

  public

  # Copy the production's roles to this show's custom roles, in this show's
  # own shape. An act-based show copies the lineup as is. A show cast by roles
  # (its own, or overriding an act-based production) needs one role per name:
  # intermission markers are left behind, a run of adjacent look-alike acts
  # ("Dancer, Dancer, Dancer") becomes one "Dancer ×3", and any name that
  # still repeats gets a " (2)" suffix.
  # Returns { production_role_id => custom_role } — every source role of a
  # merged run maps to the one role it folded into.
  def copy_roles_from_production!
    source_roles = production.roles.production_roles.to_a
    runs = if act_based?
      source_roles.map { |role| [ role ] }
    else
      CastingModeConverter.mergeable_runs(source_roles) # drops breaks
    end

    # The production's segments come along by name; their hours are set here.
    segments = act_based? ? production.order_segments.to_h { |from| [ from.id, order_segments.create!(position: from.position, name: from.name) ] } : {}
    taken_names = Set.new
    copied_from = {}
    runs.each_with_index do |run, index|
      role = run.first
      new_role = custom_roles.new(
        name: act_based? ? role.name : CastingModeConverter.unique_name(role.name, taken_names),
        position: act_based? ? role.position : index,
        production: production,
        # Multi-person and category fields
        quantity: run.sum(&:quantity),
        category: role.category,
        # A show role stays a show role on an act-based night; a role-based
        # night has no lineup for it to sit outside of, so the flag drops.
        standing: act_based? && role.standing?,
        # A spot the production keeps for a show: this date chooses which
        show_spot: (role[:show_spot] if act_based?),
        order_segment: segments[role.order_segment_id]
      )

      new_role.fill_like(role)
      new_role.save!

      run.each { |source| copied_from[source.id] = new_role }
    end
    copied_from
  end

  # Copy-at-creation for act-based shows (see the after_create). Checking
  # custom_roles rather than the use_custom_roles flag self-heals shows whose
  # flag was copied without their role rows (series rebuilds). A production
  # with no default lineup yet leaves the show inheriting — it materializes
  # lazily on the first running-order edit instead.
  def should_materialize_running_order?
    casting_enabled? && act_based? && custom_roles.none? &&
      production&.roles&.production_roles&.exists?
  end

  def materialize_running_order!
    copy_roles_from_production!
    # update_columns: no assignments exist yet, so skip the
    # clear_assignments_on_custom_roles_toggle dance.
    update_columns(use_custom_roles: true)
  end

  # Whether this show's running order still reads like the production's
  # default lineup — same acts, breaks, and show roles in the same order.
  # Every act-based show owns a copy, so the interesting fact is an actual
  # difference, not the copy itself. A legacy show still rendering the
  # production's roles trivially matches.
  def running_order_matches_default?
    return true unless use_custom_roles?

    # A date that has set hours or times has an order of its own
    return false if self[:order_by_times] || order_segments.any? { |segment| segment.starts_minute || segment.own_times? }

    # Each spot, with which segment it is in (by the segment's place and name)
    signature = ->(roles, segments) {
      places = segments.each_with_index.to_h { |segment, index| [ segment.id, [ index, segment.name.to_s ] ] }
      roles.map { |r| [ r.category, r.name.to_s.downcase.strip, r.quantity, r.standing?, r[:show_spot].present? && r.guest_show_id.nil?, places[r.order_segment_id] ] }
    }
    order_segments.map { |segment| segment.name.to_s } == production.order_segments.map { |segment| segment.name.to_s } &&
      signature.call(custom_roles.sort_by { |r| [ r.position || 0, r.created_at ] }, order_segments.to_a) ==
        signature.call(production.roles.production_roles.to_a, production.order_segments.to_a)
  end

  # Coming dates that still have the production's running order as it is
  # now and nobody cast: the ones that take a change to it (Tim, 2026-12-18:
  # a date that "hasn't been cast yet ... doesn't show my new starting
  # running order"). A date with a cast, or an order of its own, keeps its own.
  def self.following_order_of(production)
    production.shows.where(date_and_time: Time.current..).where.missing(:show_person_role_assignments)
              .includes(:order_segments, :custom_roles).select { |show| show.use_custom_roles? && show.running_order_matches_default? }
  end

  # Lazy path for shows that predate copy-at-creation (or whose production had
  # no lineup when they were created): give the show its own roles and remap
  # its existing assignments onto them. Every running-order mutation calls
  # this first. No-op once the show owns its roles.
  #
  # Returns { production_role_id => custom_role } — the caller's request may
  # carry role ids from a board rendered BEFORE this ran (that board served
  # production roles), so endpoints translate incoming ids through this map.
  # Empty hash when the show already owned its roles.
  def ensure_custom_running_order!
    return {} if use_custom_roles?

    transaction do
      copied_from = copy_roles_from_production!
      show_person_role_assignments.reload.each do |assignment|
        target = copied_from[assignment.role_id]
        if target
          assignment.update_columns(role_id: target.id)
        else
          # Their role vanished from the production lineup — nothing to remap onto.
          assignment.destroy!
        end
      end
      # Several acts of one name fold into one role with that many spots
      # (a date cast by roles in a production cast by acts): each person
      # takes a spot of their own.
      show_person_role_assignments.reload.group_by(&:role_id).each_value do |together|
        next if together.size < 2 || together.map(&:position).uniq.size == together.size

        together.sort_by { |one| [ one.position.to_i, one.id ] }.each_with_index { |one, i| one.update_columns(position: i + 1) }
      end
      # Notification records ride along — they're matched per (person, role),
      # so they must point at the copies too.
      copied_from.each do |source_id, copy|
        show_cast_notifications.where(role_id: source_id).update_all(role_id: copy.id, updated_at: Time.current)
      end
      update_columns(use_custom_roles: true, updated_at: Time.current)
      copied_from
    end
  end

  # Get vacancies where the person can't make this show but is still cast.
  # Includes:
  # - Cancelled vacancies (producer chose "don't find a replacement" for linked events)
  # - Open vacancies (looking for replacement but not filled yet)
  # Does NOT include filled or cancelled vacancies.
  # Filled = someone else claimed the role
  # Cancelled = the person reclaimed their spot (they can make it now)
  # Returns a hash: { [role_id, assignable_type, assignable_id] => vacancy }
  def cant_make_it_vacancies_by_assignment
    # Find vacancies where someone can't make it - includes:
    # - open: vacancy created, looking for replacement
    # - finding_replacement: actively seeking replacement
    # - not_filling: producer decided not to fill, person still can't make it
    # Does NOT include:
    # - filled: someone else claimed the role
    # - cancelled: the person reclaimed their spot (they can now make it)
    vacancies = RoleVacancy
      .where(status: %w[open finding_replacement not_filling])
      .joins("LEFT JOIN role_vacancy_shows ON role_vacancy_shows.role_vacancy_id = role_vacancies.id")
      .where("role_vacancies.show_id = ? OR role_vacancy_shows.show_id = ?", id, id)
      .includes(:role, :affected_shows)
      .distinct

    # Build lookup hash keyed by [role_id, assignable_type, assignable_id]
    result = {}
    vacancies.each do |vacancy|
      # Check if this specific show is affected (for linked events)
      affected_show_ids = vacancy.affected_shows.pluck(:id)
      is_affected = affected_show_ids.empty? || affected_show_ids.include?(id) || vacancy.show_id == id

      next unless is_affected && vacancy.vacated_by.present?

      key = [ vacancy.role_id, vacancy.vacated_by_type, vacancy.vacated_by_id ]
      result[key] = vacancy
    end
    result
  end

  # Alias for backward compatibility
  alias_method :cancelled_vacancies_by_assignment, :cant_make_it_vacancies_by_assignment

  # Batch form of #cant_make_it_vacancies_by_assignment: one vacancy query for
  # the whole show list instead of one per show. Returns
  #   { show_id => { [role_id, assignable_type, assignable_id] => vacancy } }
  # with an entry for every given show id.
  def self.cant_make_it_vacancies_by_assignment_for(show_ids)
    result = show_ids.index_with { {} }
    return result if show_ids.empty?

    vacancies = RoleVacancy
      .where(status: %w[open finding_replacement not_filling])
      .joins("LEFT JOIN role_vacancy_shows ON role_vacancy_shows.role_vacancy_id = role_vacancies.id")
      .where("role_vacancies.show_id IN (:ids) OR role_vacancy_shows.show_id IN (:ids)", ids: show_ids)
      .includes(:role, :affected_shows, :vacated_by)
      .distinct

    vacancies.each do |vacancy|
      next if vacancy.vacated_by.blank?

      key = [ vacancy.role_id, vacancy.vacated_by_type, vacancy.vacated_by_id ]
      touched_ids = ([ vacancy.show_id ] + vacancy.affected_shows.map(&:id)).compact
      (touched_ids & show_ids).each { |sid| result[sid][key] = vacancy }
    end
    result
  end

  private

  def create_sign_up_form_instances
    # Find all repeated forms for this production that match this show
    production.sign_up_forms.repeated.active.find_each do |form|
      form.create_instance_for_show!(self) if form.matches_event?(self)
    end
  end

  def sync_sign_up_form_instances_on_cancel
    # When a show is canceled, cancel all its sign-up form instances
    if canceled?
      SignUpFormInstance.where(show_id: id).find_each do |instance|
        instance.update!(status: "cancelled") unless instance.cancelled?
      end
    else
      # If uncanceled, set to initializing and let the job determine actual state
      SignUpFormInstance.where(show_id: id, status: "cancelled").find_each do |instance|
        instance.update!(status: "initializing")
      end
      # Run status job to calculate correct state based on current time
      UpdateSignUpStatusesJob.perform_now
    end
  end

  def sync_sign_up_form_instances_on_date_change
    # When a show's date/time changes, recalculate opens_at, closes_at, edit_cutoff_at for all instances
    SignUpFormInstance.where(show_id: id).find_each do |instance|
      form = instance.sign_up_form
      service = SlotManagementService.new(form)

      new_opens_at = service.send(:calculate_opens_at, self)
      new_closes_at = service.send(:calculate_closes_at, self)
      new_edit_cutoff_at = service.send(:calculate_edit_cutoff_at, self)

      # Update the instance with recalculated dates and reset status to recalculate
      instance.update!(
        opens_at: new_opens_at,
        closes_at: new_closes_at,
        edit_cutoff_at: new_edit_cutoff_at,
        status: "initializing"
      )
    end

    # Run status job to calculate correct state based on current time
    UpdateSignUpStatusesJob.perform_now
  end

  def cleanup_sign_up_form_instances
    # When a show is deleted, destroy all its sign-up form instances
    # This cascades to slots and registrations via dependent: :destroy
    SignUpFormInstance.where(show_id: id).destroy_all
  end

  def follow_suggested_name_on_event_type_change
    previous = self.class.suggested_name(production_name: production&.name,
                                         event_type: event_type_was,
                                         third_party: production&.type_third_party? || false)
    self.secondary_name = suggested_name if secondary_name.strip == previous
  end

  def invalidate_production_caches
    # Invalidate production dashboard cache when show changes
    Rails.cache.delete("production_dashboard_#{production_id}")
    # Invalidate production public profile cache
    Rails.cache.delete(production.public_profile_cache_key) if production
    # NOTE: show_info_card uses cache key versioning with updated_at,
    # so it auto-invalidates when show.updated_at changes
  end

  def nullify_primary_show_references
    # Explicitly nullify any event linkages that reference this show as primary_show
    # This is needed because dependent: :nullify on has_one may not work with destroy_all
    EventLinkage.where(primary_show_id: id).update_all(primary_show_id: nil)
  end

  # When true, per-show contract-payment sync is skipped. Used where shows are
  # destroyed en masse and the caller manages the payment links itself (contract
  # cancel, production merge) — letting the sync fire mid-destroy re-links a
  # payment to the show being deleted (Contract#find_payment_for_show writes
  # show_id back "for future lookups") and the FK then blocks the DELETE.
  def self.skip_contract_payment_sync?
    ActiveSupport::IsolatedExecutionState[:skip_contract_payment_sync]
  end

  def self.without_contract_payment_sync
    previous = ActiveSupport::IsolatedExecutionState[:skip_contract_payment_sync]
    ActiveSupport::IsolatedExecutionState[:skip_contract_payment_sync] = true
    yield
  ensure
    ActiveSupport::IsolatedExecutionState[:skip_contract_payment_sync] = previous
  end

  def sync_contract_payments
    return if self.class.skip_contract_payment_sync?

    # Sync contract payments when the show or its financials change — on create,
    # update, destroy, or a financials edit. Whether this show's deal settles
    # from financials at all is the service's call (revenue splits and
    # minus-fee deals both do), and it reads the contract off the show's own
    # space rental, so a production carrying several contracts still settles
    # each show on the one that booked it.
    ContractPaymentSyncService.new(self).call
    # A date canceled (or brought back) on a deal paid in a few payments
    # changes what those payments still come to (ContractPaymentPlan).
    space_rental&.contract&.settle_payment_plan! if !destroyed? && saved_change_to_canceled?
  end

  def poster_content_type
    return unless poster.attached? && !poster.content_type.in?(%w[image/jpeg image/jpg image/png])

    errors.add(:poster, "Poster must be a JPEG, JPG, or PNG file")
  end

  def location_or_online_required
    return if location.present? || location_id.present? || is_online? || place_to_be_announced?
    # Its place is the show it follows: the other organization's venue.
    return if follows_contract?

    errors.add(:base, "Please select a location, mark this event as online, or say its location is to be announced")
  end

  # A venue is an organization's own: a raw location_id from a form put a
  # show at another org's venue (its address on our pages, and our show in
  # its room-booking overlap checks). Checked when the venue changes, so a
  # show already saved somewhere odd can still be edited otherwise.
  def location_in_production_organization
    return if location.nil? || production.nil?
    return if location.organization_id == production.organization_id

    errors.add(:location, "must be one of your organization's locations")
  end

  # Free orgs are capped at Organization::FREE_MONTHLY_EVENT_LIMIT non-canceled
  # events per calendar month. This is the guaranteed backstop; controllers
  # catch the same condition earlier for a friendlier upgrade prompt. Paid orgs
  # and canceled events are never blocked.
  def within_free_event_limit
    return if canceled?
    return if date_and_time.blank?
    # A contract's dates always arrive (Tim, 2026-11-17), and they don't
    # count toward the month (Organization#events_in_month): the limit is
    # for the dates an organization adds itself.
    return if follows_contract?

    organization = production&.organization
    return if organization.nil?
    return unless organization.at_event_limit?(date_and_time)

    month_label = date_and_time.strftime(date_and_time.year == Time.current.year ? "%B" : "%B %Y")
    errors.add(:base,
               "This organization has reached its free plan limit of " \
               "#{Organization::FREE_MONTHLY_EVENT_LIMIT} events for #{month_label}. " \
               "Upgrade to Pro for unlimited events.")
  end

  def clear_assignments_on_custom_roles_toggle
    # Get all shows that need to be cleared (this show + linked shows)
    shows_to_clear = if linked?
      event_linkage.shows.to_a
    else
      [ self ]
    end

    # Determine if we're toggling OFF (switching to production roles)
    toggling_off = !use_custom_roles?

    shows_to_clear.each do |show_to_clear|
      # Clear all assignments for the show
      show_to_clear.show_person_role_assignments.destroy_all

      # Update linked shows (but not this show - it will be saved with the record)
      if show_to_clear != self
        # Delete custom roles if toggling OFF
        show_to_clear.custom_roles.destroy_all if toggling_off

        # Sync the use_custom_roles flag and clear finalized status
        show_to_clear.update_columns(
          use_custom_roles: use_custom_roles?,
          casting_finalized_at: nil
        )
      end
    end

    # Also unmark this show as finalized (will be saved with the record)
    self.casting_finalized_at = nil
  end

  # Determine if we should clear assignments when toggling custom roles
  def should_clear_assignments_on_toggle?
    use_custom_roles_changed? && !skip_assignment_clear_on_role_toggle
  end

  def record_show_removal
    ShowChanges.record_removal(self)
    ContractDateNotices.record(self, kind: "removed")
  end

  # The cast and staff to notify (ShowChanges), and, on a signed contract's
  # date, the contractor's side (ContractDateNotices).
  def record_show_change
    if saved_change_to_canceled?
      canceled? ? ShowChanges.record_cancel(self) : ShowChanges.close_cancel(self)
      ContractDateNotices.record(self, kind: canceled? ? "canceled" : "restored")
    elsif saved_change_to_date_and_time?
      was = date_and_time_before_last_save
      ShowChanges.record_move(self, was_starts_at: was, was_ends_at: was + (ends_at - date_and_time))
      ContractDateNotices.record(self, kind: "moved", was_starts_at: was)
    end
  end

  # The contracts with a request waiting on this date. Read before the show
  # goes: the request's link to it is cleared when it does.
  def remember_date_request_contracts
    @date_request_contract_ids = ContractDateRequest.waiting.where(show_id: id).pluck(:contract_id)
  end

  def settle_contract_date_requests
    contract_ids = Array(@date_request_contract_ids)
    if destroyed?
      # remembered above
    elsif previously_new_record?
      # A new date may be the one somebody asked to add.
      rental_contract_id = space_rental_id && SpaceRental.where(id: space_rental_id).pick(:contract_id)
      contract_ids += ContractDateRequest.waiting.where(kind: "add", contract_id: rental_contract_id).pluck(:contract_id) if rental_contract_id
    else
      # Any save: the last one in a transaction may not be the one that moved it.
      contract_ids += ContractDateRequest.waiting.where(show_id: id).pluck(:contract_id)
    end
    return if contract_ids.empty?

    Contract.where(id: contract_ids.uniq).find_each { |contract| ContractDateRequests.settle!(contract, by: Current.user) }
  rescue StandardError => e
    # Never let a request's bookkeeping undo or fail a date change that's
    # already saved; the daily pass (ContractDateRequestsSweepJob) catches up.
    Rails.logger.error("[ContractDateRequests] show #{id}: #{e.class}: #{e.message}")
  end

  public

  # Follows another organization's contract date (LinkedDates).
  def follows_contract? = linked_show_id.present?

  # Kept from a contract connection that has since ended: it's this
  # organization's own date now, and no longer follows the other's changes.
  def released_from_contract? = released_connection_id.present?

  # Where it happens: its own location, or the venue of the date it follows.
  def venue_location = location || (linked_show&.location if follows_contract?)

  # Whose accessibility answers a cast member reads for this date: its room
  # (a room inherits the location's answers), or the location itself. A date
  # that follows a contract date reads the other organization's venue.
  def venue_access_owner
    room = location ? location_space : (linked_show&.location_space if follows_contract?)
    room || venue_location
  end

  # The room worth naming: nil at a location with one room (Tim, 2026-11-18;
  # Location#several_rooms?). Every show with a location sits in a room now,
  # and "Main room" alone says nothing, so those shows read as their location
  # the way they did before rooms were on everything.
  def named_room
    room = location_space
    return nil unless room

    place = location_id == room.location_id ? location : room.location
    room if place&.several_rooms?
  end

  def room_name = named_room&.name

  # Where it is, in a word: the room at a location with several, else the
  # location.
  def place_name = room_name || location&.name

  TO_BE_ANNOUNCED = "Location to be announced"

  # The organization whose date this follows, for "Booked at …".
  def followed_organization = (linked_show&.production&.organization if follows_contract?)

  private

  def follows_its_contract_date
    return if following_contract || will_save_change_to_linked_show_id?

    seller = followed_organization&.name || "the organization it's booked with"
    if will_save_change_to_date_and_time? || will_save_change_to_canceled?
      errors.add(:base, "This date is booked at #{seller} and is set by the contract. To move or cancel it, request a change from #{seller}.")
    elsif will_save_change_to_location_id? || will_save_change_to_is_online?
      errors.add(:base, "This date is booked at #{seller}: its location is theirs.")
    end
  end

  def keep_a_followed_date
    return unless follows_contract? && !following_contract && !destroyed_by_association

    errors.add(:base, "This date is booked at #{followed_organization&.name || 'another organization'} and can't be deleted here.")
    throw :abort
  end

  # Read before the show goes: the link to it is cleared when it does.
  def remember_following_shows
    @following_show_ids = following_shows.pluck(:id)
  end

  def keep_following_shows_in_step
    if destroyed?
      LinkedDates.source_removed!(Array(@following_show_ids), was: self)
    elsif previously_new_record?
      LinkedDates.source_added!(self) if space_rental_id
    else
      LinkedDates.source_changed!(self)
    end
  rescue StandardError => e
    # A date change already saved never fails because another organization's
    # copy couldn't follow; the daily pass (LinkedDates.sweep!, from
    # ContractDateRequestsSweepJob) catches up.
    Rails.logger.error("[LinkedDates] show #{id}: #{e.class}: #{e.message}")
  end

  def publish_api_change
    poster_changed = @poster_changed
    description_changed = @description_changed
    @poster_changed = @description_changed = false
    changed = saved_changes.keys & (API_CHANGE_FIELDS + %w[canceled])
    changed << "description" if description_changed
    changed << "poster" if poster_changed
    event = if saved_change_to_canceled? && canceled then "show.canceled"
    elsif (saved_changes.keys & API_CHANGE_FIELDS).any? || poster_changed || description_changed then "show.changed"
    end
    return unless event

    organization = production&.organization
    Webhooks.safely(event) do
      TimeZones.use(organization&.time_zone || TimeZones.default) do
        Webhooks.publish(organization, event) { { show: Api::Presenters.show(self), changed: changed } }
      end
    end
  end
end
