# frozen_string_literal: true

module TalentPoolsHelper
  # "Chosen by hand", "Fills itself · 2 productions"
  def pool_kind(pool, productions = nil)
    [ pool.fills_itself? ? "Fills itself" : "Chosen by hand", ("#{productions} #{'production'.pluralize(productions)}" if productions) ].compact.join(" · ")
  end

  # The line under a pool's name: who casts from it, or can.
  def pool_used_words(pool, productions)
    return "Only #{pool.production.name} casts from this pool." if pool.own?
    return "Only #{names_in_short(pool.chosen_productions.order(:name).pluck(:name))} can cast from this pool." unless pool.any_production?
    return "No production casts from this pool yet. Choose it on a production’s “Who you cast from” page." if productions.empty?

    "#{names_in_short(productions.map(&:name))} #{productions.one? ? 'casts' : 'cast'} from this pool."
  end

  # Three names at most: "Burly-Oke, Comic-Tease!, and 28 more"
  def names_in_short(names)
    names = [ *names.first(2), "#{names.size - 2} more" ] if names.size > 3
    names.to_sentence
  end

  # One pill of the two lists.
  CASTING_PILL = "inline-flex items-center rounded-full bg-pink-100 px-2.5 py-0.5 text-xs font-medium text-pink-700"
  def casting_pill(name) = tag.span(name, class: CASTING_PILL)

  # "Does [Stand-up] or [Clown] and is good for [Family shows]"
  def pool_rule(pool)
    does, good_for = pool.casting_labels.sort_by { |label| label.name.downcase }.partition { |label| label.kind == CastingLabel::DOES }
    parts = []
    parts << safe_join([ "Does ", safe_join(does.map { |label| casting_pill(label.name) }, " or ") ]) if does.any?
    parts << safe_join([ does.any? ? "is good for " : "Is good for ", safe_join(good_for.map { |label| casting_pill(label.name) }, " and ") ]) if good_for.any?
    safe_join(parts, " and ")
  end

  # What deleting a pool does, and that it never deletes a person.
  def pool_delete_words(pool, count, productions)
    words = []
    if count.positive?
      words << "This deletes the pool, not the #{count == 1 ? 'person' : "#{count} people"} in it."
      words << "They stay in Contacts, in any other pool they are in, and in the dates they are cast in."
    end
    words << "#{names_in_short(productions.map(&:name))} will no longer cast from this pool." if productions.any?
    words << "Nobody is in it." if words.empty?
    words.join(" ")
  end

  # { production_id => its next date } for the production selector.
  def next_dates_for(productions)
    Show.where(production_id: productions.map(&:id), canceled: false, date_and_time: Time.current..).group(:production_id).minimum(:date_and_time)
  end
end
