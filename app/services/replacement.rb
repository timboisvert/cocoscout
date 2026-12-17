# frozen_string_literal: true

# What can take a spot someone dropped out of, and who that makes worth
# inviting. An act doesn't have to be replaced by the same kind of act: the
# clown can't make it, and any act will do. Whoever accepts brings their own
# kind, and the act takes its name on that date only.
class Replacement
  ANY = "any"
  SAME = "same"
  DOES = "does"
  RULES = [ ANY, SAME, DOES ].freeze

  Option = Struct.new(:rule, :title, :detail, keyword_init: true)

  attr_reader :vacancy, :rule

  def initialize(vacancy, rule: nil, label_ids: nil)
    @vacancy = vacancy
    @settled = RULES.include?(rule) || vacancy.take_rule.present?
    @rule = RULES.include?(rule) ? rule : vacancy.take_rule
    @rule = default_rule unless @rule && offered?(@rule)
    @label_ids = (label_ids || vacancy.take_label_ids).map(&:to_i).reject(&:zero?).uniq
  end

  def show = vacancy.show
  def role = vacancy.role
  def production = show.production
  def organization = production.organization
  def act? = role.act?(show: show)

  # The first choice when nothing is chosen yet: any act for an act, and a
  # role's own list for a role that has one.
  def default_rule = act? ? ANY : (role.narrowed? ? SAME : ANY)
  def offered?(rule) = rule != SAME || role.narrowed?

  def options
    [ Option.new(rule: ANY, title: act? ? "Any act" : "Anyone this production casts from", detail: any_detail),
      (Option.new(rule: SAME, title: same_title, detail: people_words(count(SAME))) if role.narrowed?),
      Option.new(rule: DOES, title: "Something else", detail: nil) ].compact
  end

  # The "What they do" names to choose from under Something else
  def choices = @choices ||= organization.casting_labels.does.by_name.to_a

  def label_ids
    case rule
    when DOES then @label_ids & choices.map(&:id)
    when ANY then act_label_ids
    else role.fill_label_ids
    end
  end

  def labels = choices.select { |label| label_ids.include?(label.id) }

  # Everyone the choice makes worth inviting, whoever else is busy or invited
  def people = @people ||= people_for(rule).to_a

  def count(rule) = people_for(rule).count

  # Does the act take the name of what its new performer does? Only an act,
  # only when something other than the same kind may take it, and only on a
  # date with a running order of its own to change.
  def renames? = act? && rule != SAME && !show.linked?

  # What the act would be called if this person took it: the first allowed
  # thing they do, unless they do what the act already is.
  def kind_for(person, does = nil)
    return unless renames?

    theirs = does || CastingLabels.new(organization).names_by_person([ person ], CastingLabel::DOES).fetch(person.id, [])
    return if theirs.any? { |name| name.casecmp?(role.name) }

    allowed = rule == ANY && act_label_ids.empty? ? theirs : labels.map(&:name)
    (theirs & allowed).first
  end

  # The words for what is wanted, for the invitation: "Juggling or Magic"
  def spot_words = labels.map(&:name).to_sentence(two_words_connector: " or ", last_word_connector: ", or ")

  # Which invitation this choice sends
  def template_key
    return "vacancy_invitation" unless @settled && act? && rule != SAME

    rule == DOES && labels.any? ? VacancyTemplates::INVITE_KIND : VacancyTemplates::INVITE_ANY
  end

  # The act becomes what its new performer does, on this date only: the
  # date gets a running order of its own, and the act there is renamed.
  def take!(person)
    name = kind_for(person)
    return if name.blank?

    copies = show.ensure_custom_running_order!
    spot = copies[vacancy.role_id] || show.available_roles.find_by(id: vacancy.role_id)
    return unless spot

    show.role_vacancies.where(role_id: copies.keys).find_each { |one| one.update_columns(role_id: copies[one.role_id].id) } if copies.any?
    taken = show.available_roles.where.not(id: spot.id).pluck(:name)
    name = "#{name} #{(2..).find { |n| taken.exclude?("#{name} #{n}") }}" if taken.include?(name)
    label = choices.find { |one| one.name == kind_for_label(name) }
    spot.name = name
    spot.set_fill(RoleFill::DOES, label_ids: [ label.id ], person_ids: []) if label
    spot.save!
    spot
  end

  private

  def kind_for_label(name) = name.sub(/ \d+\z/, "")

  # Whoever dropped out is never their own replacement
  def pool
    people = production.cast_from_people
    vacancy.vacated_by_type == "Person" && vacancy.vacated_by_id ? people.where.not(id: vacancy.vacated_by_id) : people
  end

  def doing(ids) = pool.where(id: PersonCastingLabel.where(casting_label_id: ids).select(:person_id))

  def people_for(rule)
    case rule
    when SAME then role.narrowed? ? pool.where(id: role.eligible_members.map(&:id)) : pool
    when DOES then (@label_ids & choices.map(&:id)).any? ? doing(@label_ids) : pool.none
    else act_label_ids.any? ? doing(act_label_ids) : pool
    end
  end

  # What this date's acts are, between them: the kinds any act could be
  def act_label_ids
    @act_label_ids ||= act? ? show.available_roles.reject(&:break?).select { |one| one.act?(show: show) }.flat_map(&:fill_label_ids).uniq : []
  end

  def any_detail
    names = choices.select { |label| act_label_ids.include?(label.id) }.map(&:name)
    kinds = names.to_sentence(two_words_connector: " or ", last_word_connector: ", or ") if names.any?
    [ kinds, people_words(count(ANY)) ].compact.join(". ")
  end

  def same_title
    names = role.casting_labels.map(&:name)
    return "Only the people chosen for this #{act? ? 'act' : 'role'}" if names.empty?

    "Only #{names.to_sentence(two_words_connector: ' or ', last_word_connector: ', or ')}"
  end

  def people_words(count) = "#{count} #{'person'.pluralize(count)}"
end
