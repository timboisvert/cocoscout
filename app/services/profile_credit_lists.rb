# frozen_string_literal: true

# A performer's credits as their public profile lists them: each section in
# the order its owner keeps it in My Profile, then the credits with no
# section, under "Other credits" when there are sections above them and with
# no heading when there are none. Nothing when the performer keeps credits
# off their public profile. The public profile and the résumé it makes both
# read this, so the two never differ.
class ProfileCreditLists
  # [[heading or nil, [PerformanceCredit, ...]], ...]
  def self.for(person)
    return [] unless person.performance_credits_visible?

    lists = person.performance_sections.includes(:performance_credits).order(:position).filter_map do |section|
      [ section.name, section.performance_credits.sort_by { |credit| [ credit.position, credit.id ] } ] if section.performance_credits.any?
    end
    loose = person.performance_credits.where(performance_section_id: nil).order(:position, :id).to_a
    lists << [ (lists.any? ? "Other credits" : nil), loose ] if loose.any?
    lists
  end
end
