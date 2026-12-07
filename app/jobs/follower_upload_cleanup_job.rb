# frozen_string_literal: true

# Removes spreadsheets of followers that were uploaded and never finished
# (FollowerUpload): the file holds people's addresses, and nothing else
# would ever remove it.
class FollowerUploadCleanupJob < ApplicationJob
  queue_as :default

  def perform
    FollowerUpload.purge_abandoned!
  end
end
