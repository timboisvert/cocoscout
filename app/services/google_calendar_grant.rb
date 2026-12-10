# frozen_string_literal: true

# Giving back the permission a Google account gave CocoScout, on Disconnect.
#
# One Google account can stand behind more than one calendar here: a manager
# who connected their organization's calendar and their own (Sync my
# calendar) with the same account. Google's permission is one per account,
# so taking it back for one would cut off the other. It is given back only
# when nothing else connected is in that account.
module GoogleCalendarGrant
  # holder: an Integration or a PersonalCalendar.
  def self.release(holder)
    return if holder.refresh_token.blank? || shared?(holder)

    GoogleCalendarApi.revoke(holder.refresh_token)
  rescue GoogleCalendarApi::Error => e
    Rails.logger.warn("[Google Calendar] revoke failed: #{e.message}")
  end

  # Whether another connected calendar is in the same Google account. With
  # no account on record there is nothing to compare, and it is given back.
  def self.shared?(holder)
    email = holder.account_email
    return false if email.blank?

    organizations = Integration.google_calendar.connected.where("settings->>'account_email' = ?", email)
    people = PersonalCalendar.on_google.where("settings->>'account_email' = ?", email)
    organizations = organizations.where.not(id: holder.id) if holder.is_a?(Integration)
    people = people.where.not(id: holder.id) if holder.is_a?(PersonalCalendar)
    organizations.exists? || people.exists?
  end
end
