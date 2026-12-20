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

  # Where a visitor's "View résumé" goes: the first file the performer
  # uploaded, and with none, the résumé their profile makes once it has enough
  # on it. Nothing when they keep résumés off their public profile or there is neither.
  def profile_resume_download_path(person, uploaded)
    return rails_blob_path(uploaded.file, disposition: "inline") if uploaded
    return nil unless person.resumes_visible?

    public_profile_resume_path(person.public_key) if ProfileResumePdf.new(person, address: "").enough?
  end

  # What makes a résumé's link open it in the window over the profile
  # (resume_window_controller): the made résumé is a PDF, an uploaded one a
  # PDF or a picture. The link's own address opens it in a new tab.
  def profile_resume_window(uploaded, title)
    kind = uploaded.nil? || uploaded.file.content_type == "application/pdf" ? "pdf" : "image"
    { controller: "modal resume-window", action: "click->resume-window#fill click->modal#open", modal_id: "resume-window",
      resume_window_kind_value: kind, resume_window_title_value: title }
  end

  # The start of a long list and the rest of it, for "Show all". A button is
  # never there for one or two more: those are simply shown.
  def profile_fold(items, first)
    items.size - first < 3 ? [ items, [] ] : [ items.first(first), items.drop(first) ]
  end

  # How many of the photos under "Photos" are across, where there is room:
  # one full row while that keeps them a good size, then two.
  def profile_photo_columns(count)
    { 3 => "sm:grid-cols-3 max-w-4xl", 4 => "sm:grid-cols-4", 6 => "sm:grid-cols-6", 7 => "sm:grid-cols-4", 8 => "sm:grid-cols-4" }.fetch(count, "sm:grid-cols-5")
  end

  # How much of a bio is shown before "Read more", and how long one has to be
  # to have it at all. Most are a sentence or two and are never cut.
  BIO_START = 450
  LONG_BIO = 700

  # The start of a long bio: its first paragraphs, and when the first one is
  # long by itself, as much of it as ends with a sentence. Nothing for a bio
  # that is shown whole.
  def profile_bio_start(bio)
    words = bio.to_s.gsub(/\r\n?/, "\n").strip
    return nil if words.length <= LONG_BIO

    paragraphs = words.split(/\n{2,}/)
    start = paragraphs.shift
    start = [ start, paragraphs.shift ].join("\n\n") while paragraphs.any? && start.length + paragraphs.first.length <= BIO_START
    return start if start.length <= LONG_BIO - 100

    sentences = start.first(BIO_START)[/\A.*[.!?]["”’)]?(?=\s)/m]
    return sentences if sentences && sentences.length >= BIO_START / 3

    "#{start.truncate(BIO_START, separator: /\s/, omission: "")}…"
  end

  # The name of a credit, with the performer's own link on it when they gave one.
  def profile_credit_title(credit)
    return credit.title unless credit.link_url.present? && credit.link_url.match?(%r{\Ahttps?://}i)

    link_to(credit.title, credit.link_url, target: "_blank", rel: "noopener", class: "underline decoration-gray-300 hover:text-pink-600")
  end

  # The tick on a credit the organization that cast them confirms. said: false
  # beside words that already say it.
  def profile_confirmed_tick(said: true)
    tag.svg(tag.path(d: "M20 6 9 17l-5-5"), class: "w-[18px] h-[18px] #{"mt-0.5" if said} flex-shrink-0 text-green-800",
            role: ("img" if said), aria: (said ? { label: "Confirmed" } : { hidden: true }), data: (said ? { confirmed: true } : {}),
            viewBox: "0 0 24 24", fill: "none", stroke: "currentColor", "stroke-width": "2.5", "stroke-linecap": "round", "stroke-linejoin": "round")
  end

  # A date's line under its name: the role, then where it is.
  def profile_date_place(date)
    [ date.role_names.to_sentence.presence, profile_date_venue(date) ].compact.join(" · ")
  end

  def profile_date_venue(date) = date.place

  # Tickets for a date, as [what its button says, what plain words say]: a
  # button while they can be purchased, words otherwise, and neither with none.
  def profile_date_tickets(date)
    link = date.ticket_link
    return [ nil, nil ] if link.none?
    return [ (link.site.present? ? "Tickets on #{link.site}" : "Tickets on their site"), nil ] if link.outside?
    return [ nil, link.label ] unless link.state == :on_sale

    from = date.listing && listing_from_price_cents(date.listing)
    return [ listing_pwyc_words(date.listing), nil ] if date.listing && listing_pwyc_words(date.listing)

    [ (from && from.positive? ? listing_from_price_text(date.listing, from, word: "Tickets from") : "Get tickets"), nil ]
  end
end
