# frozen_string_literal: true

# Asks a profile video's site for its name, picture, and length, for a video
# saved without being asked about: one added before this existed, or added
# while its site couldn't be reached. Nothing changes when the site still
# can't be reached; the video shows as it did.
class ProfileVideoDetailsJob < ApplicationJob
  queue_as :default

  discard_on ActiveJob::DeserializationError

  def perform(video)
    return if video.details_checked_at.present?

    details = VideoLinkDetails.for(video)
    return unless details&.answered

    video.take_details(details)
    video.save!(validate: false)
  end
end
