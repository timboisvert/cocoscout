# frozen_string_literal: true

# Words for a performer's public page.
module PublicProfilesHelper
  # The years of a credit or a course of training, in words: "2024",
  # "2022 to 2024", "2025 to now".
  def profile_years(credit)
    return "#{credit.year_start} to now" if credit.ongoing?
    return credit.year_start.to_s if credit.year_end.blank? || credit.year_end == credit.year_start

    "#{credit.year_start} to #{credit.year_end}"
  end

  # How wide each letter of the headings' font (Coustard) is, in parts of the
  # letters' size. Anything not here counts as a wide letter.
  NAME_LETTER_WIDTHS = {
    " .'" => 0.24, "li1Ijt" => 0.36, "frJs-z" => 0.48, "ceac72g" => 0.57, "ox569349pSF" => 0.62,
    "bdkquLhvCETZny80" => 0.67, "PBYXARK" => 0.77, "DGQOVNHwU" => 0.88, "mM" => 0.99, "W" => 1.14
  }.flat_map { |letters, width| letters.chars.map { |letter| [ letter, width ] } }.to_h.freeze
  OTHER_LETTER_WIDTH = 0.8

  # The size of a name that stands where the headshot would be: as large as
  # its letters let it be. On a phone the longest word fits the width, so no
  # name is broken in the middle of a word; on a computer the whole name is
  # on one line while that keeps it large, and a longer name goes on to a
  # second. Two sizes for the page's own styles to choose from, measured
  # against the box the name is in (cqw).
  def profile_name_size(name)
    width = ->(words) { words.chars.sum { |letter| NAME_LETTER_WIDTHS.fetch(letter, OTHER_LETTER_WIDTH) }.clamp(1.0, 200.0).round(2) }
    whole = width.call(name.to_s.squish)
    longest = name.to_s.split.map { |word| width.call(word) }.max || 1.0
    wide = whole <= 10 ? "min(200px, calc(100cqw / #{whole}))" : "min(104px, calc(100cqw / #{longest}))"

    "--name-phone: min(88px, calc(100cqw / #{longest})); --name-wide: #{wide}"
  end

  # A profile's address as people say it: "cocoscout.com/danamorris".
  def profile_address_words(person)
    canonical_address(public_profile_path(person.public_key)).sub(%r{\Ahttps?://}, "")
  end

  # Where a visitor's "Download résumé" goes: the first file the performer
  # uploaded, and with none, the résumé their profile makes. Nothing when
  # they keep résumés off their public profile or there is neither.
  def profile_resume_download_path(person, uploaded)
    return rails_blob_path(uploaded.file, disposition: "attachment") if uploaded
    return nil unless person.resumes_visible?

    public_profile_resume_path(person.public_key) if ProfileResumePdf.new(person, address: "").anything?
  end
end
