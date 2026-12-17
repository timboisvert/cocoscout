# frozen_string_literal: true

# Who can fill a role or act: the one rule, for the production's own order,
# one date's order, the casting board, the casting table, and replacements.
#
#   anyone   anyone the production casts from
#   does     people who do one of these (RoleCastingLabel)
#   chosen   only the people chosen (RoleEligibility, with restricted set)
#
# It's advice, never a lock: whoever casts can cast someone else, and is told
# they aren't on the list.
module RoleFill
  extend ActiveSupport::Concern

  ANYONE = "anyone"
  DOES = "does"
  CHOSEN = "chosen"
  RULES = [ ANYONE, DOES, CHOSEN ].freeze

  included do
    has_many :role_eligibilities, dependent: :destroy, autosave: true
    has_many :role_casting_labels, dependent: :destroy, autosave: true
    has_many :casting_labels, through: :role_casting_labels

    validate :fill_rule_is_answered, if: :fill_set?
    after_save { @fill_set = @eligible_members = @fitting_person_ids = nil }
  end

  def reload(*)
    @eligible_members = @fitting_person_ids = nil
    super
  end

  def fill_rule
    return CHOSEN if restricted?

    fill_label_ids.any? ? DOES : ANYONE
  end

  # Is there a list at all?
  def narrowed? = fill_rule != ANYONE

  def fill_label_ids = kept(role_casting_labels).map(&:casting_label_id).sort
  def fill_person_ids = kept(role_eligibilities).select { |row| row.member_type == "Person" }.map(&:member_id).sort

  # Two roles with the same key can be filled by the same people.
  def fill_key
    case fill_rule
    when CHOSEN then [ CHOSEN, fill_person_ids ]
    when DOES then [ DOES, fill_label_ids ]
    else [ ANYONE, [] ]
    end
  end

  # Answer the question. Saved with the role, and only what the chosen answer
  # needs is kept.
  def set_fill(rule, label_ids: [], person_ids: [])
    rule = rule.to_s.presence_in(RULES) || ANYONE
    rule = ANYONE if break?
    @fill_set = rule
    @eligible_members = @fitting_person_ids = nil
    self.restricted = rule == CHOSEN
    put(role_casting_labels, :casting_label_id, rule == DOES ? label_ids : [])
    put(role_eligibilities, :member_id, rule == CHOSEN ? person_ids : [], member_type: "Person")
  end

  # The same answer as another role's: a date's copy of an act, a linked
  # event's, one split into several. Everyone chosen having gone leaves
  # nobody to copy, and the copy is open to anyone.
  def fill_like(source)
    rule, ids = source.fill_key
    rule = ANYONE if ids.empty?
    set_fill(rule, label_ids: ids, person_ids: ids)
  end

  # Who this production would be pointed to, A to Z. Empty when it's anyone.
  def eligible_members
    @eligible_members ||= begin
      people = case fill_rule
      when CHOSEN then Person.where(id: fill_person_ids)
      when DOES
        does = PersonCastingLabel.where(casting_label_id: fill_label_ids).select(:person_id)
        Person.where(id: production.cast_from_ids).where(id: does)
      else Person.none
      end
      people.includes(profile_headshots: { image_attachment: :blob }).to_a.sort_by { |person| person.name.downcase }
    end
  end

  # Everyone on the list, whether or not this production casts from them.
  def fitting_person_ids
    return fill_person_ids if restricted?

    @fitting_person_ids ||= PersonCastingLabel.where(casting_label_id: fill_label_ids).distinct.pluck(:person_id)
  end

  def eligible?(member)
    case fill_rule
    when ANYONE then true
    when CHOSEN then member.is_a?(Person) && fill_person_ids.include?(member.id)
    else member.is_a?(Person) && fitting_person_ids.include?(member.id)
    end
  end

  private

  def fill_set? = @fill_set.present?

  def kept(rows) = rows.reject(&:marked_for_destruction?)

  def put(rows, column, ids, extra = {})
    ids = Array(ids).map(&:to_i).reject(&:zero?).uniq
    rows.each { |row| row.mark_for_destruction unless ids.include?(row[column]) }
    (ids - kept(rows).map { |row| row[column] }).each { |id| rows.build(extra.merge(column => id)) }
  end

  def fill_rule_is_answered
    errors.add(:base, "Choose at least one person.") if @fill_set == CHOSEN && fill_person_ids.empty?
    errors.add(:base, "Choose at least one thing they do.") if @fill_set == DOES && fill_label_ids.empty?
  end
end
