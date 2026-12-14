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
end
