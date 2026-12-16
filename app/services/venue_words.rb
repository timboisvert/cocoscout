# frozen_string_literal: true

# Compares the names and addresses of places, so "Stars and Garters Theater"
# at "3914 North Clark Street" is known for "Stars & Garters" at "3914 N
# Clark St". Nothing here is shown to anyone.
module VenueWords
  # Words in a place's name that say what kind of place it is, not which one.
  KIND_WORDS = %w[theater theaters theatre theatres comedy club lounge bar cafe pub tavern hall venue stage the a an at and of].freeze

  STREET_WORDS = {
    "north" => "n", "south" => "s", "east" => "e", "west" => "w", "northeast" => "ne", "northwest" => "nw", "southeast" => "se", "southwest" => "sw",
    "street" => "st", "avenue" => "ave", "av" => "ave", "boulevard" => "blvd", "road" => "rd", "drive" => "dr", "lane" => "ln", "court" => "ct",
    "place" => "pl", "parkway" => "pkwy", "highway" => "hwy", "square" => "sq", "terrace" => "ter", "circle" => "cir", "plaza" => "plz", "trail" => "trl",
    "first" => "1st", "second" => "2nd", "third" => "3rd", "fourth" => "4th", "fifth" => "5th", "sixth" => "6th", "seventh" => "7th",
    "eighth" => "8th", "ninth" => "9th", "tenth" => "10th"
  }.freeze
  UNIT = /(?:,|\s)\s*(?:suite|ste|unit|apt|apartment|floor|fl|room|rm|#)\b?.*\z/i

  module_function

  # "The Annoyance Theatre" => "annoyance theater"
  def name_key(name)
    words = words_of(name).map { |word| word == "theatre" ? "theater" : word }
    words.shift if words.first == "the" && words.size > 1
    words.join(" ")
  end

  # The name with the kind of place left out: "iO" for "iO Theater". Where
  # nothing else is left ("The Comedy Bar"), the whole name.
  def bare_name(name)
    key = name_key(name)
    (key.split - KIND_WORDS).join(" ").presence || key
  end

  # The same name but for spelling and the word for the kind of place.
  def same_name?(one, other)
    bare_name(one).present? && bare_name(one) == bare_name(other)
  end

  # Names someone might have entered for one place: the same, one inside the
  # other ("Babs Comedy Club in Forest Park"), or a slip of a letter or two.
  def similar_names?(one, other)
    return true if same_name?(one, other)

    a = bare_name(one).split
    b = bare_name(other).split
    return false if a.empty? || b.empty?

    shorter, longer = [ a, b ].sort_by(&:size)
    return true if (shorter - longer).empty? && shorter.join.length >= 4

    joined = [ a.join, b.join ]
    distance = DidYouMean::Levenshtein.distance(*joined)
    joined.map(&:length).min >= 5 && distance <= (joined.map(&:length).max / 6.0).ceil
  end

  # A room's name. "Main Stage" and "Mainstage" are two names here: a person
  # decides whether they are one room.
  def room_key(name) = words_of(name).join(" ")

  def similar_rooms?(one, other)
    a = room_key(one).delete(" ").delete_prefix("the").delete_suffix("room").delete_suffix("theater").delete_suffix("theatre")
    b = room_key(other).delete(" ").delete_prefix("the").delete_suffix("room").delete_suffix("theater").delete_suffix("theatre")
    return false if a.empty? || b.empty?
    return true if a == b
    # "Studio 1" and "Studio 2" are a letter apart and two rooms.
    return false if a.scan(/\d+/) != b.scan(/\d+/) || [ a, b ].map(&:length).min < 5

    DidYouMean::Levenshtein.distance(a, b) <= 1
  end

  # "3914 North Clark Street, Suite 2" => "3914 n clark st"
  def street_key(address)
    words_of(address.to_s.sub(UNIT, "")).map { |word| STREET_WORDS.fetch(word, word) }.join(" ").presence
  end

  def words_of(text)
    I18n.transliterate(text.to_s).downcase.gsub("&", " and ").gsub(/['’]/, "").gsub(/[^a-z0-9 ]/, " ").split
  end
end
