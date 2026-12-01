# frozen_string_literal: true

# What one show has of its own for each item on its organization's list of
# visual assets (AssetSpec), and the one way any of it is put on, changed,
# taken off, or spread over the show's series (Tim, 2026-12-01: "solve the
# page in a way like we've done on ticketing, with overrides at the show
# level").
#
# A show uses its production's pictures and words (ProductionAssets) unless
# it has its own. A picture of its own is held to the item's specification
# by AssetCheck, as the production's is.
#
# The built-ins write through to where the app already reads a date's own:
# the Poster is the show's poster and the Wide image its wide_image, and the
# Show description and the Tagline are its ticket listing's (the listing's
# Page settings edits the same words), so its ticket page, the public files,
# and show.changed all follow. A date that isn't on the box office has no
# listing, so there it can't have its own of those two. A ShowAsset row
# holds the file or words of every other item, and remembers who added a
# picture and when; the listing's words can change on its Page settings too,
# so nothing is remembered about those.
class ShowAssets
  Item = Data.define(:spec, :record, :own, :attachment, :preview, :text, :html, :inherited, :overridable) do
    def own? = own
    def overridable? = overridable
    def image? = spec.image?

    # "poster", "wide image", "description", "tagline"; an organization's own
    # item keeps the name it was given ("EventBrite").
    def noun
      case spec.builtin
      when "wide" then "wide image"
      when "description" then "description"
      when nil then spec.name
      else spec.builtin
      end
    end

    # "1080 × 1440, PNG. Added by Mia Manager today at 2:16 PM."
    def file_words
      return nil unless own? && attachment

      blob = attachment.blob
      size = remembered? ? [ record.width, record.height ] : [ blob.metadata["width"], blob.metadata["height"] ]
      parts = []
      parts << size.join(" × ") if size.compact.size == 2
      parts << File.extname(blob.filename.to_s).delete(".").upcase.presence
      added = remembered? ? record.uploaded_words : "Added on #{attachment.attachment.created_at.strftime('%B %-d')}"
      [ parts.compact.join(", ").presence, added ].compact.join(". ") + "."
    end

    # Whether the row is about the file that is there now. A picture put on
    # some other way since (two linked events sharing a poster, say) has no
    # one to name, so it only says when.
    def remembered?
      record&.changed_at.present? && record.changed_at >= attachment.attachment.created_at - 1.minute
    end
  end

  attr_reader :show

  def initialize(show)
    @show = show
  end

  def production = show.production
  def listing = show.ticket_listing

  def specs
    @specs ||= AssetSpec.for(production.organization).to_a
  end

  def spec(id) = specs.find { |candidate| candidate.id == id.to_i }
  def builtin(key) = specs.find { |candidate| candidate.builtin == key }

  # In the order the production's tab shows them: the images, then the
  # written items.
  def items
    @items ||= (specs.select(&:image?) + specs.select(&:text?)).map { |candidate| item(candidate) }
  end

  def image_items = items.select(&:image?)
  def text_items = items.reject(&:image?)

  def item(spec)
    record = records[spec.id]
    inherited = production_assets.item(spec)
    if spec.image?
      attachment = own_attachment(spec, record)
      Item.new(spec: spec, record: record, own: attachment.present?, attachment: attachment, preview: attachment && own_preview(spec, record),
               text: nil, html: nil, inherited: inherited, overridable: true)
    else
      text, html = own_words(spec, record)
      Item.new(spec: spec, record: record, own: text.present?, attachment: nil, preview: nil, text: text, html: html,
               inherited: inherited, overridable: !listing_item?(spec) || listing.present?)
    end
  end

  # The words this date would say without its own: the production's, or for
  # the description what its ticket page would say in their place, in the
  # order TicketListing#effective_description takes them.
  def inherited_text(spec)
    if spec.builtin == "description"
      above = production.production_ticketing&.description.presence || LinkedArt.source_for_show(show)&.description.presence
      return above.to_plain_text.strip if above
    end
    production_assets.item(spec).text
  end

  # Checks the file (AssetCheck), then keeps it. Answers the check: when it
  # isn't ok, nothing changed and its message says why.
  def store_file!(spec, file, user: nil)
    check = AssetCheck.call(spec, file)
    return check unless check.ok?

    record = show.show_assets.find_or_initialize_by(asset_spec_id: spec.id)
    was_own = own_attachment(spec, record.persisted? ? record : nil).present?
    ShowAsset.transaction do
      case spec.builtin
      when "poster" then show.update!(poster: file)
      when "wide" then show.update!(wide_image: file)
      else record.file.attach(file)
      end
      remember!(record, user, was_own, width: check.width, height: check.height)
    end
    reset!
    check
  end

  # Keeps this date's own words for a written item; blank words go back to
  # the production's. The Show description's words are rich text.
  def store_text!(spec, words, user: nil)
    words = words.to_s.strip
    return remove!(spec) if ActionController::Base.helpers.strip_tags(words).strip.blank?

    case spec.builtin
    when "description" then listing.update!(description: words)
    when "tagline" then listing.update!(tagline: words.first(spec.max_length || AssetSpec::TAGLINE_MAX_LENGTH))
    else
      record = show.show_assets.find_or_initialize_by(asset_spec_id: spec.id)
      was_own = record.text_value.present?
      record.text_value = spec.max_length ? words.first(spec.max_length) : words
      remember!(record, user, was_own)
    end
    reset!
    true
  end

  # Back to the production's.
  def remove!(spec)
    record = records[spec.id]
    current = item(spec)
    return false unless current.own? || record

    ShowAsset.transaction do
      case spec.builtin
      when "poster"
        if show.poster.attached?
          show.poster.purge
          show.publish_poster_change
        end
      when "wide" then show.wide_image.purge if show.wide_image.attached?
      when "description" then listing&.update!(description: nil)
      when "tagline" then listing&.update!(tagline: nil)
      else record.file.purge_later if record&.file&.attached?
      end
      record&.destroy!
    end
    reset!
    true
  end

  # The other dates of the show's series, soonest first.
  def series_dates
    @series_dates ||= show.recurring? ? show.recurrence_siblings.order(:date_and_time).to_a : []
  end

  # How many of the other dates already use this very file.
  def series_sharing(spec)
    blob = item(spec).attachment&.blob
    return 0 unless blob && series_dates.any?

    ids = series_dates.map(&:id)
    scope = case spec.builtin
    when "poster" then ActiveStorage::Attachment.where(record_type: "Show", record_id: ids, name: "poster")
    when "wide" then ActiveStorage::Attachment.where(record_type: "Show", record_id: ids, name: "wide_image")
    else ActiveStorage::Attachment.where(record_type: "ShowAsset", record_id: ShowAsset.where(show_id: ids, asset_spec_id: spec.id).select(:id), name: "file")
    end
    scope.where(blob_id: blob.id).count
  end

  # Puts this show's own picture on every other date of its series. They
  # share the one file, so nothing is uploaded again. Returns how many dates
  # changed.
  def copy_to_series!(spec, user: nil)
    mine = item(spec)
    return 0 unless mine.image? && mine.own?

    blob = mine.attachment.blob
    # Every date or none: one date that can't be saved leaves the series as it was.
    ShowAsset.transaction do
      series_dates.count do |date|
        theirs = ShowAssets.new(date)
        next false if theirs.item(spec).attachment&.blob&.id == blob.id

        theirs.send(:share!, spec, blob, user, width: mine.record&.width, height: mine.record&.height)
        true
      end
    end
  end

  private

  def production_assets
    @production_assets ||= ProductionAssets.new(production)
  end

  def records
    @records ||= show.show_assets.includes(:uploaded_by_user, file_attachment: :blob).index_by(&:asset_spec_id)
  end

  # The two written items a date says on its ticket page.
  def listing_item?(spec) = spec.builtin.in?(%w[description tagline])

  def own_attachment(spec, record)
    file = case spec.builtin
    when "poster" then show.poster
    when "wide" then show.wide_image
    else record&.file
    end
    file if file&.attached? && file.blob&.persisted?
  end

  def own_preview(spec, record)
    case spec.builtin
    when "poster" then show.safe_poster_variant(:small)
    when "wide" then show.safe_wide_image_variant(:small)
    else record&.preview
    end
  end

  # [plain words, HTML for the editor] or [nil, nil].
  def own_words(spec, record)
    case spec.builtin
    when "description"
      body = listing&.description
      body.present? ? [ body.to_plain_text.strip, body.body.to_html ] : [ nil, nil ]
    when "tagline" then [ listing&.tagline.presence, nil ]
    else [ record&.text_value.to_s.strip.presence, nil ]
    end
  end

  def remember!(record, user, was_own, width: nil, height: nil)
    record.assign_attributes(uploaded_by_user: user, uploaded_by_name: user&.person&.name, last_change: was_own ? "replaced" : "added",
                             changed_at: Time.current)
    record.assign_attributes(width: width, height: height) if width && height
    record.save!
  end

  # Another date's file, put on this one (#copy_to_series!).
  def share!(spec, blob, user, width:, height:)
    record = show.show_assets.find_or_initialize_by(asset_spec_id: spec.id)
    was_own = own_attachment(spec, record.persisted? ? record : nil).present?
    ShowAsset.transaction do
      case spec.builtin
      when "poster" then show.update!(poster: blob)
      when "wide" then show.update!(wide_image: blob)
      else record.file.attach(blob)
      end
      remember!(record, user, was_own, width: width, height: height)
    end
  end

  def reset!
    @records = nil
    @items = nil
    show.reload
  end
end
