# frozen_string_literal: true

# An event type as it reads inside a sentence: "show", "an open mic",
# "shows and workshops".
module EventTypeWords
  module_function

  def word(event_type)
    EventTypes.labels[event_type.to_s].to_s.downcase
  end

  def plural(event_type)
    word(event_type).pluralize
  end

  def with_article(event_type)
    w = word(event_type)
    "#{w.match?(/\A[aeiou]/) ? 'an' : 'a'} #{w}"
  end

  # Several kinds, in the event types' own order.
  def plural_sentence(event_types)
    (EventTypes.all & Array(event_types).map(&:to_s)).map { |type| plural(type) }.to_sentence
  end
end
