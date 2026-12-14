# frozen_string_literal: true

class Production < ApplicationRecord
  # Delete cast_assignment_stages first since they reference both audition_cycles and talent_pools
  before_destroy :delete_cast_assignment_stages
  before_destroy :delete_talent_pool_memberships

  # When this Production is the canonical source of truth for an Open Mic
  # Finder listing (post-migration), this points to the public Mic record.
  has_one :mic, dependent: :nullify

  has_many :posters, dependent: :destroy
  include ContentNotes::Owner
  # Visual asset specifications (Tim, 2026-11-19): what this production has
  # for its organization's list, its own additional files, and the link that
  # asks someone outside for them.
  has_many :production_assets, dependent: :destroy
  has_many :asset_requests, dependent: :destroy
  has_many :shows, dependent: :destroy
  has_many :ticket_discount_codes, dependent: :destroy
  # What every show of it needs (Services tab; see ShowServices).
  has_many :production_service_needs, dependent: :destroy
  has_many :event_linkages, dependent: :destroy
  has_many :audition_cycles, dependent: :destroy
  has_many :access_needs, dependent: :destroy
  has_many :audition_requests, through: :audition_cycles
  has_many :talent_pools, dependent: :destroy
  has_many :talent_pool_shares, dependent: :destroy
  has_many :roles, -> { where(show_id: nil) }, dependent: :delete_all  # Production-level roles only
  has_many :all_roles, class_name: "Role", dependent: false  # All roles including show-specific
  has_many :show_person_role_assignments, through: :shows
  has_many :production_permissions, dependent: :delete_all
  has_many :production_notification_settings, dependent: :delete_all
  has_many :team_invitations, dependent: :destroy
  has_many :questionnaires, dependent: :destroy
  has_many :sign_up_forms, dependent: :destroy
  has_many :course_offerings, dependent: :destroy
  # A course's own settings and price periods (CourseSetup, CoursePrices).
  has_one :course_setup, dependent: :destroy
  # A course's instructors, used by every run that has none of its own (CourseInstructors).
  has_many :course_instructors, dependent: :destroy
  has_many :course_price_periods, dependent: :destroy
  has_many :course_waitlist_entries, dependent: :destroy
  has_many :messages, dependent: :destroy
  has_many :payout_schemes, dependent: :destroy
  has_many :show_payouts, through: :shows
  has_many :production_expenses, dependent: :destroy
  # FK-carrying rows with no lifecycle of their own — must not block deletion.
  # payout_scheme_defaults are deleted (not nullified): production_id NULL means
  # "org-wide default", so nullifying would silently promote the scheme.
  has_many :audition_wizard_states, dependent: :delete_all
  has_many :casting_table_productions, dependent: :delete_all
  has_many :payout_scheme_defaults, dependent: :delete_all

  # Advances
  has_many :person_advances, dependent: :destroy

  # Agreements
  belongs_to :agreement_template, optional: true
  has_many :agreement_signatures, dependent: :destroy
  has_many :agreement_requests, dependent: :destroy

  belongs_to :organization
  # A production can be the subject of many contracts over time (each contract books
  # more dates/space rentals for the same show).
  has_many :contracts, dependent: :nullify

  # Backwards-compatible accessor: "the" contract for this production, i.e. the most
  # recent one. Prefer show.space_rental&.contract when you need the contract for a
  # specific show, since a production may carry several contracts.
  # The production's contract: the newest one that's still live. A cancelled
  # contract never speaks for the production while another one runs
  # (Improvised Animorphs had a cancelled flat deal picked over its running
  # revenue share, so the Money hub showed it as nothing; 2026-11-02).
  def contract
    if contracts.loaded?
      all = contracts.to_a
      (all.reject(&:status_cancelled?).presence || all).max_by { |c| [ c.created_at, c.id ] }
    else
      contracts.where.not(status: "cancelled").order(:created_at, :id).last || contracts.order(:created_at, :id).last
    end
  end

  # The running contract a third-party production's name and description are
  # changed through (Amend → Change the basic info), so the two never drift
  # apart. Nil for in-house productions and once its contracts are done.
  def basics_contract
    return nil unless type_third_party?

    contracts.status_active.order(:created_at, :id).last
  end

  include HasWideImage
  include Monogram
  include SharedPublicAddress

  # Ticketing set up for the whole production, and each show's listing.
  has_one :production_ticketing, dependent: :destroy

  # Where people get tickets (the Tickets question, TicketsAnswer): not asked
  # yet, sold on CocoScout, somewhere else (tickets_url), or no tickets.
  TICKETS_MODES = %w[unset cocoscout elsewhere none].freeze
  validates :tickets_mode, inclusion: { in: TICKETS_MODES }
  validates :tickets_url, format: { with: %r{\Ahttps?://\S+\z}, message: "must start with http:// or https://" }, allow_blank: true

  # The folder where the production keeps its files on Google Drive, Dropbox,
  # or OneDrive: one link, shown next to its documents to everyone in the
  # production (Tim, 2026-11-19). The service's own sharing decides who can
  # open it; we only show the link.
  DOCUMENTS_LINK_PROVIDERS = {
    google_drive: { name: "Google Drive", hosts: %w[drive.google.com docs.google.com] },
    dropbox: { name: "Dropbox", hosts: %w[dropbox.com www.dropbox.com] },
    onedrive: { name: "OneDrive", hosts: %w[onedrive.live.com onedrive.com 1drv.ms], host_suffixes: %w[.sharepoint.com] }
  }.freeze
  normalizes :documents_link_url, with: ->(v) { v.strip.presence }
  normalizes :documents_link_name, with: ->(v) { v.strip.presence }
  before_validation :tidy_documents_link
  validate :documents_link_from_a_known_service
  validates :documents_link_name, length: { maximum: 100 }

  def documents_link? = documents_link_url.present? && documents_link_provider.present?

  def documents_link_provider
    host = begin
      URI.parse(documents_link_url.to_s).host.to_s.downcase
    rescue URI::InvalidURIError
      ""
    end
    return nil if host.blank?
    DOCUMENTS_LINK_PROVIDERS.find do |_key, p|
      p[:hosts].include?(host) || Array(p[:host_suffixes]).any? { |s| host.end_with?(s) }
    end&.first
  end

  def documents_link_provider_name = DOCUMENTS_LINK_PROVIDERS.dig(documents_link_provider, :name)

  has_many :ticket_listings
  # cocoscout.com/t/CODE: the production's one short code (kept while dates come
  # and go) and any named links a manager made for it.
  has_many :short_links, as: :target, dependent: :destroy
  has_one :short_link, -> { canonical }, as: :target

  # Rich text for production-wide notes (legacy — superseded by documents).
  has_rich_text :notes
  # What the production is: shown on its ticket page and public listing, and
  # the words its ticketing setup and each date's listing can override.
  has_rich_text :description

  # Rich-text documents & handbooks. `documents` are the ones this production
  # *owns* (its primary); `applied_documents` is everything that applies to it,
  # including shared documents whose home is a different production.
  has_many :documents, class_name: "ProductionDocument", dependent: :destroy
  has_many :document_productions, dependent: :destroy
  has_many :applied_documents, through: :document_productions, source: :production_document

  normalizes :contact_email, with: ->(e) { e.strip.downcase }

  # Casting source determines how performers are assigned to shows in this production
  # Talent pool now includes click-to-add functionality (formerly hybrid behavior)
  enum :casting_source, {
    talent_pool: "talent_pool",   # Traditional casting from production members (with click-to-add)
    sign_up: "sign_up",           # Self-service registration via sign-up forms
    manual: "manual"              # Admin manually adds names/emails
  }, default: :talent_pool, prefix: :casting

  # Casting mode: fill named positions (Host, Performer ×6) or build a running
  # order of acts (Magic, Clown, Intermission, Magic…) and cast each act. Acts
  # are Role records either way — the mode changes how casting is presented and
  # how act-based pay derives each performer's act count.
  enum :casting_mode, {
    role_based: "role_based",
    act_based: "act_based"
  }, default: :role_based

  # Whether people are cast in this production (Tim, 2026-11-18): the stored
  # answer, casts_people, "We cast people in this production" or "We don't
  # cast people in this production". A new date follows it
  # (Show.casting_default_for), and the casting board and the production's
  # page say which it is. casting_setup_completed says the set-up questions
  # (who is cast, roles or acts, the roles, which dates) have been answered:
  # by the new-production wizard, by Set up casting, or by adding a role.
  #
  #   :off         we don't cast people in it
  #   :not_set_up  we do, and nothing has been set up yet
  #   :on          we do, and it's set up
  def casting_state
    return :off unless casts_people?

    casting_setup_completed? ? :on : :not_set_up
  end

  def casting_not_set_up? = casting_state == :not_set_up

  # Which dates are cast, chosen the way Ticketing chooses which dates it
  # sells (Tim, 2026-11-18): all performances, only some kinds of events, or
  # only the dates picked. A date's own switch (shows.casting_enabled) is
  # still what every screen reads; this is what a new date starts from and
  # what saving the choice brings the coming dates into line with
  # (Show.casting_default_for, CastingAnswer.choose_rule!).
  CASTING_EVENT_MATCHING = %w[all event_types manual].freeze
  validates :casting_event_matching, inclusion: { in: CASTING_EVENT_MATCHING }
  before_validation { self.casting_event_type_filter = Array(casting_event_type_filter).compact_blank.map(&:to_s).uniq & EventTypes.all }

  # The kinds of event a new date is cast for. "All performances" is every
  # kind that takes a cast (a show, a class, a workshop, an open mic), never
  # a rehearsal or a meeting; picked dates have no kinds.
  def casting_event_types
    case casting_event_matching
    when "event_types" then casting_event_type_filter.presence || EventTypes.casting_enabled_defaults
    when "manual" then []
    else EventTypes.casting_enabled_defaults
    end
  end

  # Whether a new date of this kind starts with casting on.
  def casts_event_type?(event_type)
    casts_people? && casting_event_types.include?(event_type.presence&.to_s || "show")
  end

  # What a new date starts with, as a sentence that's true for this
  # production's choice. cast: false reads it for a production people
  # aren't cast in.
  def casting_dates_words(cast: casts_people?)
    return "Every new date starts with casting off." unless cast

    kinds = casting_event_types
    if casting_event_matching == "manual"
      "A new date starts with casting off until you pick it."
    elsif (EventTypes.all - kinds).empty?
      "Every new date starts with casting on."
    else
      on = kinds.map { |kind| EventTypes.labels[kind].to_s.downcase.pluralize }
      off = (EventTypes.all - kinds).map { |kind| EventTypes.labels[kind].to_s.downcase.pluralize }
      "New #{on.to_sentence} start with casting on. #{off.to_sentence.upcase_first} start with it off."
    end
  end

  # How a show's payout calculation is chosen (Settle up, Tim, 2026-11-04):
  # once for the production (every show starts from its calculation), or
  # asked for each show on the day's page. Either way the production's
  # rows (PayoutSchemeDefault) are the record of what it chose.
  PAYOUT_CALCULATION_MODES = %w[production each_show].freeze
  validates :payout_calculation_mode, inclusion: { in: PAYOUT_CALCULATION_MODES }

  def asks_calculation_each_show? = payout_calculation_mode == "each_show"

  # Production type: in-house (our production), third-party (renter/contractor), or course (education program)
  enum :production_type, {
    in_house: "in_house",
    third_party: "third_party",
    course: "course"
  }, default: :in_house, prefix: :type

  # Scopes for archiving
  scope :active, -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }
  scope :courses, -> { where(production_type: "course") }

  # Canonical intent-named scopes for production type.
  # Prefer these over inline production_type filters so the rules live in one place.
  # See docs/production_listing_audit.md
  #
  # castable     – productions we run casting/auditions/sign-ups/talent pools for (in-house only)
  # schedulable  – productions that have shows/events we manage (in-house + third-party, never courses)
  # non_contract – productions we own outright, not governed by a contract (in-house + course);
  #                e.g. advances we run ourselves, or shows that can be transferred between productions
  scope :castable, -> { where(production_type: "in_house") }
  scope :schedulable, -> { where.not(production_type: "course") }
  scope :non_contract, -> { where.not(production_type: "third_party") }

  validates :name, presence: true
  validates :tagline, length: { maximum: 150 }
  validates :genre, inclusion: { in: -> { ProductionGenres.keys } }, allow_nil: true
  validates :contact_email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_blank: true
  validates :public_key, uniqueness: true, allow_nil: true
  validates :public_key,
            format: { with: /\A[a-z0-9][a-z0-9-]{2,29}\z/, message: "must be 3-30 characters, lowercase letters, numbers, and hyphens only" }, allow_blank: true
  validate :public_key_not_reserved
  validate :public_key_change_frequency
  validate :within_free_production_limit, on: :create
  # Set while a production is being made to hold another organization's
  # contract dates (LinkedDates.create_production!): it doesn't count toward
  # the Producer plan's one production.
  attr_accessor :from_contract

  # Callbacks
  before_validation :generate_public_key, on: :create
  before_validation :downcase_public_key
  before_validation { self.tagline = tagline.to_s.squish.presence }
  before_save :track_public_key_change
  before_save :note_description_change
  after_create :create_default_talent_pool

  # Cache invalidation
  after_commit :invalidate_caches
  after_commit :resync_auto_named_shows, on: :update, if: :saved_change_to_name?
  after_commit :publish_details_change, on: :update

  # Each production has exactly one talent pool
  # This is the canonical way to access it
  def talent_pool
    talent_pools.first || create_default_talent_pool
  end

  # Returns the shared talent pool if this production is linked to one,
  # otherwise returns its own talent pool
  # If organization is in single talent pool mode, returns the org pool
  def effective_talent_pool
    # Check organization-level setting first
    if organization.talent_pool_single?
      return organization.talent_pool
    end

    # Per-production mode: check for shared pool, then own pool.
    # Goes through the association so preloaded callers skip the query.
    shared_pool = talent_pool_shares.first&.talent_pool
    shared_pool || talent_pool
  end

  # Returns true if this production uses a shared talent pool from another production
  def uses_shared_pool?
    talent_pool_shares.any?
  end

  # Returns IDs for the effective talent pool (shared or own)
  # Useful for queries that need talent_pool_id IN (...)
  def effective_talent_pool_ids
    [ effective_talent_pool.id ]
  end

  # Returns all unique people assigned to any show in this production
  # Includes both direct Person assignments and Group member expansions
  def cast_people
    # Get person IDs directly assigned to shows
    person_ids = show_person_role_assignments
      .where(assignable_type: "Person")
      .pluck(:assignable_id)
      .uniq

    # Get group IDs assigned to shows, then expand to their members
    group_ids = show_person_role_assignments
      .where(assignable_type: "Group")
      .pluck(:assignable_id)
      .uniq

    if group_ids.any?
      group_member_ids = GroupMembership.where(group_id: group_ids).pluck(:person_id)
      person_ids = (person_ids + group_member_ids).uniq
    end

    Person.where(id: person_ids)
  end

  # Returns true if this production's talent pool is shared with other productions
  def shares_talent_pool?
    talent_pool.talent_pool_shares.exists?
  end

  # Returns all productions that share the same effective talent pool
  def shared_pool_productions
    effective_talent_pool.all_productions.where.not(id: id)
  end

  # The pools other productions here already share, which this production
  # could use in place of its own. None while it is in a shared pool itself:
  # only one share per production is ever read, so a second would be state
  # nobody can see.
  def joinable_shared_pools
    return TalentPool.none if organization.talent_pool_single? || production_type != "in_house"
    return TalentPool.none if uses_shared_pool? || shares_talent_pool?

    TalentPool.joins(:production)
              .where(productions: { organization_id: organization_id, production_type: "in_house" })
              .where(id: TalentPoolShare.select(:talent_pool_id))
              .where.not(production_id: id)
  end

  # Sibling productions in the same organization (for sharing UI)
  def sibling_productions
    organization.productions.where.not(id: id).order(:name)
  end

  # Archive methods
  def archived?
    archived_at.present?
  end

  def archive!
    update!(archived_at: Time.current) unless archived?
  end

  def unarchive!
    update!(archived_at: nil) if archived?
  end

  def active_audition_cycle
    if audition_cycles.loaded?
      audition_cycles.detect(&:active)
    else
      audition_cycles.find_by(active: true)
    end
  end

  # For backwards compatibility during transition
  def audition_cycle
    active_audition_cycle
  end

  def audition_sessions
    active_audition_cycle&.audition_sessions || AuditionSession.none
  end

  def cast_assignment_stages
    active_audition_cycle&.cast_assignment_stages || CastAssignmentStage.none
  end

  def next_show
    shows.where("date_and_time > ?", Time.current).order(:date_and_time).first
  end

  def primary_poster
    if posters.loaded?
      posters.detect(&:is_primary)
    else
      posters.find_by(is_primary: true)
    end
  end

  # The production's main poster as an image variant, or nil when it has
  # none. Productions are pictured by their poster (3:4) and wide image
  # (16:9); there are no logos.
  def safe_poster_variant(variant_name)
    primary_poster&.safe_image_variant(variant_name) || art_lender&.primary_poster&.safe_image_variant(variant_name)
  end

  # A production whose dates follow a contract another organization wrote
  # shows that organization's production's pictures and words where it has
  # none of its own (Tim, 2026-12-06: "none of the posters came over";
  # one shared set, read through, never copied). The other direction, the
  # contractor's own pictures on the seller's ticket pages, is LinkedArt.
  # Nil for every other production; asked once per record.
  def art_lender
    return @art_lender if defined?(@art_lender)

    @art_lender = ContractConnection.connected.where(linked_production_id: id).order(:created_at)
                                    .includes(contract: :production).first&.contract&.production
  end

  # The wide image to show: its own, else the lender's.
  def shown_wide_image_variant(variant_name)
    return safe_wide_image_variant(variant_name) if wide_image.attached?

    art_lender&.wide_image&.attached? ? art_lender.safe_wide_image_variant(variant_name) : nil
  end

  def invalidate_caches
    # Invalidate dashboard cache
    Rails.cache.delete("production_dashboard_#{id}")
    # Invalidate public profile cache
    Rails.cache.delete(public_profile_cache_key)
    # Invalidate roles count cache - use explicit key pattern
    # The cache key is: ["production_roles_count_v1", id, roles.maximum(:updated_at)]
    # Since we can't predict the timestamp, we need a different approach
    # Touch updated_at to invalidate via cache key versioning
  end

  # production.changed: the name, tagline, description, or poster an
  # organization's own website shows for this production is different now, so
  # the website can rebuild itself with the new one (Tim, 2026-11-30). poster:
  # true when a Poster says its picture changed (Poster#publish_production_change).
  def publish_details_change(poster: false)
    changed = saved_changes.keys & %w[name tagline]
    changed << "description" if @description_changed
    changed << "poster" if poster
    @description_changed = false
    return if changed.empty?

    Webhooks.safely("production.changed") do
      TimeZones.use(organization&.time_zone || TimeZones.default) do
        Webhooks.publish(organization, "production.changed") { { production: Api::Presenters.production(self), changed: changed } }
      end
    end
  end

  # The description is its own record, saved after this one, so whether this
  # save changes it is asked here, while it still knows.
  def note_description_change
    @description_changed = association(:rich_text_description).loaded? && rich_text_description&.changed? || false
  end

  # Cache key for public profile - used for HTTP caching and fragment caching
  # Raise this when the listing's page changes for a reason its data
  # doesn't show, so a browser's saved copy stops counting as current.
  # 2: a course's listing lost its "Cast" (it listed the course's students),
  # and a copy saved before that still had them on it.
  PUBLIC_PROFILE_ETAG_VERSION = 2

  def public_profile_cache_key
    "production_public_profile_v1_#{id}"
  end

  # Get the last modified time for public profile caching
  # Considers production itself, posters, shows, and cast members
  def public_profile_last_modified
    timestamps = [ updated_at ]

    # Include poster updates
    if posters.any?
      timestamps << posters.maximum(:updated_at)
    end

    # Tickets: a date going on sale or selling out changes the page's Get tickets.
    timestamps << TicketListing.where(production_id: id).maximum(:updated_at)
    timestamps << TicketingProfile.where(organization_id: organization_id).maximum(:updated_at)

    # Include show updates for upcoming shows
    upcoming = shows.where("date_and_time > ?", Time.current)
    if upcoming.any?
      timestamps << upcoming.maximum(:updated_at)
    end

    # Include talent pool updates (affects cast members)
    if talent_pool
      timestamps << talent_pool.updated_at
    end

    timestamps.compact.max || updated_at
  end

  # ETag for HTTP caching
  def public_profile_etag
    Digest::MD5.hexdigest([
      PUBLIC_PROFILE_ETAG_VERSION,
      id,
      public_profile_last_modified.to_i,
      show_cast_members,
      show_upcoming_events,
      public_profile_enabled
    ].join("-"))
  end

  # Its ticket page's address: ticketing's own (Sales & page), else this
  # production's public URL.
  def ticket_page_key
    production_ticketing&.page_key.presence || public_key
  end

  # Public profile methods
  def update_public_key(new_key)
    return false if new_key == public_key

    old_keys_array = old_keys.present? ? JSON.parse(old_keys) : []
    old_keys_array << public_key unless old_keys_array.include?(public_key)

    self.public_key = new_key
    self.old_keys = old_keys_array.to_json
    save
  end

  # Check if an event type is publicly visible for this production
  # Uses the unified show_upcoming_events settings
  def event_type_publicly_visible?(event_type)
    # If show_upcoming_events is disabled, nothing is visible
    return false unless show_upcoming_events?

    # If mode is "all", all event types are visible
    return true if show_all_upcoming_event_types?

    # If mode is "specific", check if this event type is in the list
    show_upcoming_event_type?(event_type)
  end

  # Get all shows that are publicly visible for this production
  def publicly_visible_shows
    shows.where(canceled: false).select do |show|
      show.public_profile_visible?
    end
  end

  # Get upcoming shows that are publicly visible
  def publicly_visible_upcoming_shows
    publicly_visible_shows.select { |show| show.date_and_time > Time.current }
  end

  # Get parsed cast talent pool IDs array
  def parsed_cast_talent_pool_ids
    return [] if cast_talent_pool_ids.blank?

    JSON.parse(cast_talent_pool_ids)
  rescue JSON::ParserError
    []
  end

  # Check if the talent pool should be shown (for backwards compatibility)
  def show_all_talent_pools?
    true
  end

  # Get unique cast members (people and groups) from the talent pool
  # Returns an array of mixed Person and Group objects
  #
  # A course has no cast to show. Its talent pool is its students (and its
  # instructors), so the listing printed everyone registered for the course,
  # by name and photo, under "Cast". The course's own page names its
  # instructors.
  def public_cast_members
    return [] unless show_cast_members?
    return [] if type_course?
    return [] unless talent_pool

    memberships = talent_pool.talent_pool_memberships

    # Get unique member_type/member_id pairs
    member_refs = memberships.pluck(:member_type, :member_id).uniq

    # Group by type and fetch
    person_ids = member_refs.select { |type, _| type == "Person" }.map(&:last)
    group_ids = member_refs.select { |type, _| type == "Group" }.map(&:last)

    people = Person.where(id: person_ids)
    groups = Group.where(id: group_ids)

    # Combine and sort by name
    (people.to_a + groups.to_a).sort_by(&:name)
  end

  # Get parsed upcoming event types array
  def parsed_show_upcoming_event_types
    return [] if show_upcoming_event_types.blank?

    JSON.parse(show_upcoming_event_types)
  rescue JSON::ParserError
    []
  end

  # Check if all event types should be shown for upcoming events (empty means all)
  def show_all_upcoming_event_types?
    show_upcoming_events_mode.blank? || show_upcoming_events_mode == "all"
  end

  # Check if a specific event type should be shown in upcoming events
  def show_upcoming_event_type?(event_type)
    return true if show_all_upcoming_event_types?

    parsed_show_upcoming_event_types.include?(event_type.to_s)
  end

  def create_default_talent_pool
    pool = talent_pools.create!(name: "Talent Pool")

    # In single talent pool mode, also link this production to the org pool
    # so existing queries find members through talent_pool_shares
    if organization&.talent_pool_single?
      org_pool = organization.talent_pool
      if org_pool && org_pool.id != pool.id
        TalentPoolShare.find_or_create_by!(production: self, talent_pool: org_pool)
      end
    end

    pool
  end

  # Contract-related helpers
  def third_party?
    type_third_party?
  end

  # True when we run casting/auditions/sign-ups/talent pools for this production.
  # Mirrors Production.castable. See docs/production_listing_audit.md
  def castable?
    type_in_house?
  end

  # Agreement methods

  # Returns true if this production requires performers to sign an agreement
  def agreement_required?
    agreement_required && agreement_template.present?
  end

  # Returns the agreement content for this production
  def agreement_content
    agreement_template&.content
  end

  # Render agreement with variables substituted for a specific person
  def rendered_agreement_content(person = nil)
    return nil unless agreement_template

    variables = {
      production_name: name,
      organization_name: organization.name,
      performer_name: person&.name || "Performer",
      current_date: Date.current.strftime("%B %-d, %Y")
    }
    agreement_template.render_content(variables)
  end

  # Check if a person has signed the agreement
  def agreement_signed_by?(person)
    agreement_signatures.exists?(person: person)
  end

  # Get signature for a person
  def agreement_signature_for(person)
    agreement_signatures.find_by(person: person)
  end

  # People in talent pool who haven't signed
  def people_without_agreement_signature
    return Person.none unless agreement_required?

    signed_person_ids = agreement_signatures.pluck(:person_id)
    member_ids = effective_talent_pool.members.select { |m| m.is_a?(Person) }.map(&:id)
    Person.where(id: member_ids).where.not(id: signed_person_ids)
  end

  # Count of signed vs total in talent pool
  def agreement_signature_stats
    return { signed: 0, total: 0, percent: 100 } unless agreement_required?

    total = effective_talent_pool.members.select { |m| m.is_a?(Person) }.count
    signed = agreement_signatures.count
    percent = total > 0 ? (signed * 100.0 / total).round : 100

    { signed: signed, total: total, percent: percent }
  end

  # Per-person roster for the producer grid: every Person in the talent pool with
  # their agreement state — :signed, :awaiting (sent, not yet signed), or
  # :not_sent — plus the relevant timestamps. Sorted signed → awaiting →
  # not_sent, then by name. Returns [] unless an agreement is configured.
  def agreement_roster
    return [] unless agreement_template.present?

    people = effective_talent_pool.members.select { |m| m.is_a?(Person) }
    signatures = agreement_signatures.index_by(&:person_id)
    requests = agreement_requests.index_by(&:person_id)

    people.map { |person|
      signature = signatures[person.id]
      request = requests[person.id]
      status = if signature then :signed
      elsif request then :awaiting
      else :not_sent
      end

      {
        person: person,
        status: status,
        signed_at: signature&.signed_at,
        sent_at: request&.sent_at,
        send_count: request&.send_count
      }
    }.sort_by { |row| [ { signed: 0, awaiting: 1, not_sent: 2 }[row[:status]], row[:person].name.to_s.downcase ] }
  end

  # Roster counts for the summary line: { signed:, awaiting:, not_sent:, total: }.
  def agreement_roster_counts
    counts = agreement_roster.each_with_object(Hash.new(0)) { |row, memo| memo[row[:status]] += 1 }
    {
      signed: counts[:signed],
      awaiting: counts[:awaiting],
      not_sent: counts[:not_sent],
      total: counts.values.sum
    }
  end

  private

  def tidy_documents_link
    if documents_link_url.blank?
      self.documents_link_name = nil
    elsif documents_link_name.blank?
      self.documents_link_name = documents_link_provider_name
    end
  end

  def documents_link_from_a_known_service
    return if documents_link_url.blank?
    return if documents_link_url.start_with?("https://") && documents_link_provider.present?
    errors.add(:documents_link_url, "has to be a link from Google Drive, Dropbox, or OneDrive")
  end

  # Shows still carrying the name we suggested for them follow the production
  # when it's renamed. Without this, renaming "Improv Jam" to "Jam Night" would
  # leave every show holding "Improv Jam Show" as though somebody had typed it,
  # and every row would print it as a subtitle. Shows whose name was actually
  # chosen ("Opening Night") are left alone.
  def resync_auto_named_shows
    was, now = saved_change_to_name
    return if was.blank? || now.blank?

    touched = false
    shows.distinct.pluck(:event_type).compact.each do |event_type|
      old_suggestion = Show.suggested_name(production_name: was, event_type: event_type, third_party: type_third_party?)
      new_suggestion = Show.suggested_name(production_name: now, event_type: event_type, third_party: type_third_party?)
      next if old_suggestion == new_suggestion

      # update_all, not each-and-save: a rename shouldn't fire per-show calendar
      # and sign-up syncs. updated_at moves by hand so the show-card caches,
      # which key off it, don't serve the old name.
      changed = shows.where(event_type: event_type, secondary_name: old_suggestion)
                     .update_all(secondary_name: new_suggestion, updated_at: Time.current)
      touched ||= changed.positive?
    end

    invalidate_caches if touched
  end

  def generate_public_key
    return if public_key.present?
    return if name.blank? # Can't generate without a name

    self.public_key = PublicKeyService.generate(name)
  end

  def downcase_public_key
    self.public_key = public_key.downcase if public_key.present?
  end

  def public_key_not_reserved
    return if public_key.blank?

    reserved = YAML.safe_load_file(
      Rails.root.join("config", "reserved_public_keys.yml"),
      permitted_classes: [],
      permitted_symbols: [],
      aliases: true
    )
    return unless reserved.include?(public_key)

    errors.add(:public_key, "is reserved for CocoScout system pages")
  end

  def public_key_change_frequency
    return if public_key_was.nil? || public_key == public_key_was # No change or new record
    return if public_key_changed_at.nil? # First time changing

    cooldown_days = YAML.load_file(Rails.root.join("config", "profile_settings.yml"))["url_change_cooldown_days"]
    days_since_last_change = (Time.current - public_key_changed_at) / 1.day
    return unless days_since_last_change < cooldown_days

    errors.add(:public_key, "was changed too recently.")
  end

  def track_public_key_change
    return unless public_key_changed? && !new_record?

    # Store the old key
    old_keys_array = old_keys.present? ? JSON.parse(old_keys) : []
    old_key = public_key_was

    # Add the old key to the array if it's not already there and not nil
    if old_key.present? && !old_keys_array.include?(old_key)
      old_keys_array << old_key
      self.old_keys = old_keys_array.to_json
    end

    # Update the timestamp
    self.public_key_changed_at = Time.current
  end

  def delete_cast_assignment_stages
    # Delete all cast_assignment_stages for all audition_cycles in this production
    CastAssignmentStage.where(audition_cycle_id: audition_cycles.pluck(:id)).delete_all
  end

  def delete_talent_pool_memberships
    # Delete all talent_pool_memberships for this production's talent pool
    TalentPoolMembership.joins(:talent_pool).where(talent_pools: { production_id: id }).delete_all

    # Delete all auditions before deleting audition_requests or audition_sessions
    # Auditions reference both audition_requests and audition_sessions
    audition_session_ids = AuditionSession.joins(:audition_cycle).where(audition_cycles: { production_id: id }).pluck(:id)
    auditions = Audition.where(audition_session_id: audition_session_ids)
    AuditionVote.where(audition_id: auditions.select(:id)).delete_all
    auditions.delete_all
  end

  # Producer plan is limited to Organization::FREE_PRODUCTION_LIMIT active,
  # schedulable productions. Courses and archived productions don't count.
  # Controllers catch this earlier for a friendlier upgrade prompt.
  def within_free_production_limit
    return if from_contract
    return if type_course?
    return if archived?
    return if organization.nil?
    return unless organization.at_production_limit?

    errors.add(:base,
               "The Producer plan includes one production. " \
               "Upgrade to Pro to run unlimited productions.")
  end
end
