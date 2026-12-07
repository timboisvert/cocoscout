# frozen_string_literal: true

# The check on an email look's colors (Newsletters, Your look). It speaks
# only when words would be hard to read: a button's words are always white,
# and links are drawn in the button color on the white email, so one color
# that is too light spoils both. The page color sits behind the email and
# carries no words, so it is never a problem by itself.
module EmailLookCheck
  # Under 3 to 1 against white, words stop being readable (the lowest the
  # accessibility guidelines accept for large type and for controls).
  HARD_TO_READ = 3.0
  WHITE = "#ffffff"

  module_function

  # Full sentences about what is hard to read, or none.
  def sentences(organization)
    for_colors(accent: organization.email_accent)
  end

  def for_colors(accent:)
    return [] if contrast(accent, WHITE) >= HARD_TO_READ

    [ "White words on this #{color_word(accent)} would be hard to read, and so would links in it. Choose a darker color for buttons and lines." ]
  end

  # How far apart two colors are, from 1 (the same) to 21 (black on white).
  def contrast(one, other)
    lighter, darker = [ luminance(one), luminance(other) ].sort.reverse
    (lighter + 0.05) / (darker + 0.05)
  end

  def luminance(hex)
    red, green, blue = channels(hex).map do |value|
      value <= 0.03928 ? value / 12.92 : ((value + 0.055) / 1.055)**2.4
    end
    (0.2126 * red) + (0.7152 * green) + (0.0722 * blue)
  end

  # The color's everyday name: "red", "yellow", "gray".
  def color_word(hex)
    red, green, blue = channels(hex)
    high, low = [ red, green, blue ].max, [ red, green, blue ].min
    light = (high + low) / 2
    spread = high - low
    saturation = spread.zero? ? 0 : spread / (1 - ((2 * light) - 1).abs)
    # Nearly black and nearly white read as that, whatever tint they carry.
    return "black" if light < 0.14
    return "white" if light > 0.96
    return "gray" if saturation < 0.12 || spread < 0.04

    hue = if high == red then ((green - blue) / spread) % 6
    elsif high == green then ((blue - red) / spread) + 2
    else ((red - green) / spread) + 4
    end * 60
    case hue
    when 0...15, 345..360 then "red"
    when 15...45 then "orange"
    when 45...70 then "yellow"
    when 70...165 then "green"
    when 165...200 then "teal"
    when 200...255 then "blue"
    when 255...290 then "purple"
    else "pink"
    end
  end

  def channels(hex)
    hex.to_s.delete("#").scan(/../).map { |pair| pair.to_i(16) / 255.0 }
  end
end
