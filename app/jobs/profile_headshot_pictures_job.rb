# frozen_string_literal: true

# Makes the small pictures of a headshot that has a frame, so the first page
# it is on does not wait for them. A headshot whose picture was not on this
# machine when it was saved (sent straight to storage) is placed here first.
class ProfileHeadshotPicturesJob < ApplicationJob
  queue_as :default
  discard_on ActiveRecord::RecordNotFound
  discard_on ActiveJob::DeserializationError
  discard_on ActiveStorage::FileNotFoundError, ActiveStorage::InvariableError

  def perform(headshot, place: false)
    return unless headshot.image.attached?

    if place && headshot.frame.blank?
      found = headshot.image.blob.open { |file| HeadshotFrame.place(file.path) }
      # Saving it asks for this job again, for the pictures.
      headshot.update!(frame: found.to_h) if found && headshot.reload.frame.blank?
      return
    end
    return unless headshot.placed

    ProfileHeadshot::SIZES.each_key { |size| headshot.picture(size).processed }
  end
end
