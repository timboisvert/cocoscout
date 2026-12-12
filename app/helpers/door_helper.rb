# frozen_string_literal: true

module DoorHelper
  # When check-in starts for a show (DoorTonight.window), for "Check-in
  # starts …": "today at 6:00 PM", "tomorrow morning", "Fri Oct 24 at
  # 6:00 PM". Never "the door opens": that reads as the room's doors, which
  # the organization's own door note gives (Tim, 2026-12-12).
  def check_in_starts_words(listing)
    opens = DoorTonight.window(listing.show, listing.organization.ticketing_profile).begin
    day = case opens.to_date
    when Date.current then "today"
    when Date.current + 1 then "tomorrow"
    else opens.strftime("%a %b %-d")
    end
    return "#{day} at #{opens.strftime('%-l:%M %p')}" unless opens == opens.beginning_of_day

    day == "tomorrow" ? "tomorrow morning" : "the morning of #{day}"
  end
end
