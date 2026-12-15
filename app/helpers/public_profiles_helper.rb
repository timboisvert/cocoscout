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
