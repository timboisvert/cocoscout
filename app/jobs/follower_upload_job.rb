# frozen_string_literal: true

# Adds a large spreadsheet's people to a list in the background
# (FollowerUpload), removes the kept file, and notifies whoever uploaded it
# with how many were added and how many were left out.
class FollowerUploadJob < ApplicationJob
  queue_as :default

  def perform(list_id, blob_id, columns, user_id)
    list = MailingList.find_by(id: list_id)
    blob = ActiveStorage::Blob.find_by(id: blob_id)
    user = User.find_by(id: user_id)
    return blob&.purge unless list && blob

    entries = FollowerUpload.read(blob).entries(FollowerUpload::Columns.new(**columns.symbolize_keys))
    added = FollowerIntake.new(list).add!(entries, kind: "upload", added_by_person: user&.person)
    blob.purge
    notify(user, list, added, entries.size - added) if user
  end

  private

  def notify(user, list, added, left)
    people = ->(count) { "#{ActiveSupport::NumberHelper.number_to_delimited(count)} #{count == 1 ? 'person' : 'people'}" }
    left_out = if left.zero? then "Nobody was left out."
    else "#{people.(left)} #{left == 1 ? 'was' : 'were'} left out: already on the list, unsubscribed, bounced before, or not an email address."
    end
    Notifier.deliver(user: user, category: NewsletterGuards::CATEGORY, kind: "follower_upload_done", template_key: "follower_upload_done",
                     variables: { count: people.(added), list_name: list.name, left_out: left_out },
                     path: Rails.application.routes.url_helpers.manage_mailing_list_path(list), organization: list.organization, subject: list)
  rescue StandardError => e
    raise if Rails.env.test?

    Rails.logger.error("[FollowerUploadJob] notice to user #{user&.id}: #{e.class}: #{e.message}")
  end
end
