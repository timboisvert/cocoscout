# frozen_string_literal: true

class Role < ApplicationRecord
  # Who can fill it: anyone, people who do one of these, or only people chosen.
  include RoleFill

  # Role categories. performing is every ordinary role. break is a
  # running-order marker such as an intermission in an act-based lineup:
  # never cast, never counted. There used to be a third, technical
  # (backstage/crew): it's gone (Tim, 2026-11-18: crew is Staffing's now),
  # and the roles that carried it became performing
  # (CrewRolesBecomePlainRoles).
  CATEGORIES = %w[performing break].freeze
  BREAK_CATEGORY = "break"

  # System role types (for system-managed roles)
  SYSTEM_ROLE_TYPES = %w[attendees].freeze

  belongs_to :production
  belongs_to :show, optional: true  # nil for production-level roles, set for show-specific roles
  # A spot that holds another show (a contracted show inside this one, the
  # start of festivals; Tim, 2026-12-18). Nobody is cast in it here: it is
  # kept as a break, so everything that leaves a break out of casting leaves
  # it out too, and its people and pay stay with the show it points at.
  belongs_to :guest_show, class_name: "Show", optional: true
  # The stretch of the date's order it is in, on a date that has more than one.
  belongs_to :order_segment, optional: true

  has_many :show_person_role_assignments, dependent: :destroy
  has_many :run_casts, dependent: :destroy
  has_many :shows, through: :show_person_role_assignments

  has_many :vacancies, class_name: "RoleVacancy", dependent: :destroy
  # Nullify, never destroy: a cast notification is the evidence someone was
  # told about their spot — it must survive the act being cut so the removal
  # notice can still be offered.
  has_many :show_cast_notifications, dependent: :nullify
  has_many :casting_table_draft_assignments, dependent: :destroy

  # A production somebody has given a role is one whose casting is set up
  # (Production#casting_state), whichever screen the role was added on. The
  # Attendees role a sign-up form makes for itself isn't somebody's.
  after_create :mark_casting_set_up, unless: :system_managed?

  # Scopes for production vs show-specific roles
  scope :production_roles, -> { where(show_id: nil) }
  scope :show_roles, -> { where.not(show_id: nil) }
  scope :for_show, ->(show) { where(show_id: show.id) }

  # Scopes for role categories
  scope :performing, -> { where(category: "performing") }
  # Everything that takes a performer — excludes intermission-style break markers
  scope :castable, -> { where.not(category: BREAK_CATEGORY) }
  scope :breaks, -> { where(category: BREAK_CATEGORY) }

  # Scopes for system-managed roles
  scope :system_managed, -> { where(system_managed: true) }

  # Standing roles ("Show roles" in the UI — the MC, Stage Kitten ×2) sit
  # outside an act-based lineup: cast per show like any role, but not acts.
  # `lineup` is everything else — the running order in act mode.
  scope :standing, -> { where(standing: true) }
  scope :lineup, -> { where(standing: false) }

  # How a role reads in an act-based lineup editor's Type select: an act in the
  # running order, an intermission marker, or a show role alongside the lineup.
  LINEUP_KINDS = %w[act break show_role].freeze

  validates :name, presence: true
  # An act-based lineup may repeat a name ("Magic" in each half); role-based
  # lineups keep one role per name — and so do show roles, which aren't acts.
  # A show's custom lineup follows the show's effective mode (it may override
  # the production's).
  validates :name, uniqueness: { scope: [ :production_id, :show_id ], message: "already exists" },
            unless: :act?
  validate :break_only_in_act_based_production
  validate :standing_role_takes_performers
  validates :quantity, presence: true, numericality: { greater_than: 0, less_than_or_equal_to: 100 }
  validates :category, presence: true, inclusion: { in: CATEGORIES }
  validates :system_role_type, inclusion: { in: SYSTEM_ROLE_TYPES, allow_nil: true }

  default_scope { order(position: :asc, created_at: :asc) }

  # ---- Act-based lineup support -------------------------------------------
  #
  # In an act-based production a Role is an act in the running order unless
  # it's a "break" (an intermission marker that takes no performer) or a
  # standing role (a "Show role" — the MC, a stage kitten — cast alongside the
  # lineup but not part of it).

  def break?
    category == BREAK_CATEGORY
  end

  def guest_show? = guest_show_id.present?

  # A spot kept for a show: one that is chosen, or one still to be chosen
  # ("later"). Which show, contracted or a production's, is decided then.
  SHOW_SPOT_NAMES = { "later" => "Show" }.freeze
  def show_spot? = guest_show? || self[:show_spot].present?
  def show_to_choose? = self[:show_spot].present? && !guest_show?

  # What a spot is called where it's listed: a chosen show by its own name
  # as it is now, never one copied when it was chosen (Tim, 2026-12-20: "I
  # renamed ... but the old name still shows").
  def spot_title = guest_show ? guest_show.display_name : name

  # Whether this spot has a time of its own: its segment's answer, or the
  # date's when the order is one stretch. Show roles never do.
  def timed?(show: nil)
    return false if standing?
    return order_segment.own_times? if order_segment

    (show || self.show)&.order_by_times? || false
  end

  # An intermission, as opposed to a spot that holds a show.
  def intermission? = break? && !show_spot?

  def castable?
    !break?
  end

  # Is this role an act? Standing roles never are. Otherwise a show's custom
  # role follows that show's effective casting mode (which may override the
  # production's); a production role follows the production — unless it's
  # being read inside a specific show (pass show:), in which case that show's
  # mode decides. Callers with many roles should preload :show / :production
  # so this doesn't query per role.
  def act?(show: nil)
    return false if standing?

    context = show || (show_id ? self.show : nil)
    return context.act_based? if context

    production&.act_based? || false
  end

  # The act-mode editor's Type select: "act" | "break" | "show_role". Setting
  # it maps onto category + standing in one place so every editor (production
  # roles, a show's lineup, the production wizard) agrees. The flag is what
  # makes a role a show role; an act or break clears it.
  def lineup_kind
    return "show" if show_spot?
    return "break" if break?
    return "show_role" if standing?

    "act"
  end

  # What a role editor posted, made safe for the lineup it's editing. In an
  # act-based lineup the Type select posts `category` as performing (an act),
  # break (an intermission) or show_role — that becomes lineup_kind, acts and
  # breaks are one slot. A role-based lineup
  # has no kinds at all: a role is its name and how many (Tim, 2026-11-18;
  # the Performing / Technical choice is gone, crew being Staffing's now).
  # Whatever is posted there is dropped: every role is a plain one.
  def self.editor_params(permitted, act_based:)
    permitted = permitted.to_h.with_indifferent_access
    category = permitted.delete(:category).to_s
    if act_based
      kind = case category
      when BREAK_CATEGORY then "break"
      when "show_role" then "show_role"
      else "act"
      end
      permitted[:lineup_kind] = kind
      permitted[:quantity] = 1 unless kind == "show_role"
    else
      # An intermission left in a lineup that's now cast by roles becomes a
      # plain role when it's edited, as it always has.
      permitted[:lineup_kind] = "role"
    end
    permitted
  end

  def lineup_kind=(kind)
    # A spot that holds a show stays one whatever an editor posts.
    return if show_spot?

    case kind.to_s
    when "break"
      self.category = BREAK_CATEGORY
      self.standing = false
    when "show_role"
      self.category = "performing"
      self.standing = true
    when "role"
      self.category = "performing" if break?
    else
      self.category = "performing" if break?
      self.standing = false
    end
  end

  # The roles this one is ordered among: a show's custom lineup or the
  # production's default lineup. Ordered by the default scope (position).
  def siblings
    show_id ? Role.where(show_id: show_id) : Role.where(production_id: production_id, show_id: nil)
  end

  # Stable identity for matching a role across lineups (production ↔ show,
  # show ↔ linked show) when names may repeat: the name plus its ordinal among
  # same-named siblings, so the second "Magic" maps to the second "Magic".
  # In a role-based production names are unique and the ordinal is always 1.
  def match_key
    self.class.match_key_for(self, siblings.to_a)
  end

  def self.match_key_for(role, sibling_roles)
    name_key = role.name.to_s.downcase.strip
    same = sibling_roles.select { |r| r.name.to_s.downcase.strip == name_key }
    ordinal = same.index { |r| r.id == role.id } || same.size
    "#{name_key}##{ordinal + 1}"
  end

  # Match keys for a whole lineup at once (avoids N queries): { key => role }.
  def self.match_keys_for(roles)
    list = roles.to_a
    list.index_by { |r| match_key_for(r, list) }
  end

  # 1-based running-order number among castable siblings; nil for breaks.
  # Pass show: when a production role is being read inside one show, so a
  # production lineup rendered on an act-mode night is numbered.
  def lineup_number(show: nil)
    return nil unless act?(show: show)

    self.class.lineup_numbers_for(siblings.to_a)[id]
  end

  # { role_id => number } for a lineup; intermissions and standing roles are
  # omitted (neither is numbered). An act has a place in the running order,
  # and so does a spot that holds a show (Tim, 2026-12-18: "they just fit in
  # the order and we can move them around").
  def self.lineup_numbers_for(roles)
    numbers = {}
    roles.to_a.reject { |r| r.intermission? || r.standing? }.each_with_index { |r, i| numbers[r.id] = i + 1 }
    numbers
  end

  # How this role reads to a person: "Act 3 · Magic" in an act-based
  # lineup, the plain name otherwise. Pass a precomputed number when
  # rendering many roles (see CastingHelper#lineup_numbers), and show: when
  # rendering inside a specific show so its casting-mode override applies.
  def display_name(number: nil, show: nil)
    return name unless act?(show: show)
    return name if break?
    # A date that goes by times names a spot by its time, never its number
    return (starts_minute ? "#{SpotTimes.clock(starts_minute)} · #{name}" : name) if show && timed?(show: show)

    n = number || lineup_number(show: show)
    n ? "Act #{n} · #{name}" : name
  end

  # Multi-person role methods

  # Returns the total number of slots for this role
  def total_slots
    break? ? 0 : quantity
  end

  # Returns the number of filled slots for this role in a given show
  def filled_slots(show)
    show.show_person_role_assignments.where(role: self).count
  end

  # Check if this role is fully filled for a given show
  def fully_filled?(show)
    filled_slots(show) >= total_slots
  end

  private

  def mark_casting_set_up
    production.update_column(:casting_setup_completed, true) if production && !production.casting_setup_completed?
  end

  def break_only_in_act_based_production
    return unless break?
    return if show_spot?
    return if act?

    errors.add(:category, "breaks belong to act-based lineups only")
  end

  def standing_role_takes_performers
    return unless standing? && break?

    errors.add(:standing, "an intermission can't be a show role")
  end
end
