# frozen_string_literal: true

# Who can fill a role or act, in words.
module RoleFillHelper
  # "Anyone who does burlesque or dance". `names` is who was chosen, when the
  # page has looked them up already.
  def role_fill_words(role, names = nil)
    case role.fill_rule
    when RoleFill::DOES
      "Anyone who does #{either(role.casting_labels.map { |label| in_a_sentence(label.name) }.sort)}"
    when RoleFill::CHOSEN
      names ||= role.eligible_members.map(&:name)
      names.any? ? "These people: #{names_in_short(names)}" : "Only people you choose, and nobody is chosen now"
    else "Anyone this production casts from"
    end
  end

  # What deleting a role or act changes, and what it doesn't.
  def role_delete_words(role, production, cast)
    return "This takes the #{role.name.downcase} out of the running order." if role.break?
    return "Dates that already have their own running order keep it." if production.act_based? && cast.zero?
    return "It comes off every date that uses these roles." if cast.zero?

    "#{pluralize(cast, 'person')} #{cast == 1 ? 'is' : 'are'} cast in it on dates still to come, and #{cast == 1 ? 'comes' : 'come'} out of it. The #{'person'.pluralize(cast)} and the dates are not deleted."
  end

  # The same, for one date's own.
  def date_role_delete_words(role, names)
    return "This takes the #{role.name.downcase} out of this date’s running order." if role.break?
    return "It comes off this date only." if names.blank?

    "#{names.to_sentence} #{names.one? ? 'is' : 'are'} cast in it, and #{names.one? ? 'comes' : 'come'} out of it on this date. Nobody is deleted."
  end

  private

  # "burlesque, dance, or 2 more"
  def either(names)
    names = [ *names.first(2), "#{names.size - 2} more" ] if names.size > 3
    names.to_sentence(two_words_connector: " or ", last_word_connector: ", or ")
  end

  # The list's own capital goes ("Stand-up"), and "MC" keeps both of its.
  def in_a_sentence(name) = name.match?(/\A[[:upper:]][[:lower:]]/) ? name[0].downcase + name[1..] : name
end
