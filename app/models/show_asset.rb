# frozen_string_literal: true

# What one show has of its own for one of its organization's AssetSpecs
# (ShowAssets). With no row, the show uses its production's.
#
# The Poster and the Wide image live where the app already reads them (the
# show's own attachments), and their row only remembers who added them and
# when, as a ProductionAsset does for a production. For every other item it
# holds the file or the words itself. The Show description and the Tagline
# are the show's own description and tagline, and have no row.
class ShowAsset < ApplicationRecord
  include HierarchicalStorageKey

  belongs_to :show
  belongs_to :asset_spec
  belongs_to :uploaded_by_user, class_name: "User", optional: true

  has_one_attached :file, dependent: :purge_later do |attachable|
    attachable.variant :small, resize_to_limit: [ 480, 480 ], format: :jpeg, saver: { quality: 80 }
  end

  # Whose files these are, for where they are kept (StorageKeyGeneratorService).
  def organization = show.production.organization

  # A small picture of the file: images and PDFs, when it can be made.
  def preview
    return nil unless file.attached?
    return file.variant(:small) if file.variable?
    return file.preview(resize_to_limit: [ 480, 480 ]) if file.previewable?

    nil
  rescue ActiveStorage::InvariableError, ActiveStorage::UnpreviewableError, ActiveStorage::FileNotFoundError
    nil
  end

  # "Added by Mia Manager today at 2:16 PM".
  def uploaded_words
    who = uploaded_by_name.presence || uploaded_by_user&.person&.name
    at = changed_at || updated_at
    date = at.to_date == Date.current ? "today at #{at.strftime('%-l:%M %p')}" : "on #{at.strftime('%B %-d')}"
    verb = last_change == "replaced" ? "Replaced" : "Added"
    who ? "#{verb} by #{who} #{date}" : "#{verb} #{date}"
  end
end
