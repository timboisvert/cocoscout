# frozen_string_literal: true

# A show's own poster and wide image (Tim, 2026-11-30: "there are
# restrictions on the uploads on the productions one, but not on the shows
# one"). A show uses its production's two pictures unless it has its own, a
# special guest night, say. Its own are held to the same specification the
# production's are: the organization's Poster and Wide image (AssetSpec),
# checked by AssetCheck before anything is kept.
#
# This is the one way a show's picture is put on, taken off, or spread over
# its series. The poster's changes send show.changed.
class ShowImages
  KINDS = { "poster" => :poster, "wide" => :wide_image }.freeze

  Image = Data.define(:kind, :spec, :attachment, :own, :preview, :inherited_preview) do
    def own? = own
    def noun = kind == "poster" ? "poster" : "wide image"

    # "1080 × 1440, PNG. Added on November 12."
    def file_words
      return nil unless own?

      blob = attachment.blob
      size = [ blob.metadata["width"], blob.metadata["height"] ].compact
      parts = []
      parts << size.join(" × ") if size.size == 2
      parts << File.extname(blob.filename.to_s).delete(".").upcase.presence
      [ parts.compact.join(", ").presence, "Added on #{blob.created_at.strftime('%B %-d')}" ].compact.join(". ") + "."
    end
  end

  attr_reader :show

  def initialize(show)
    @show = show
  end

  def production = show.production

  def spec(kind)
    @specs ||= AssetSpec.for(production.organization).to_a
    @specs.find { |candidate| candidate.builtin == kind }
  end

  def images = KINDS.keys.map { |kind| image(kind) }

  def image(kind)
    attachment = attachment_for(kind)
    own = attachment.attached? && attachment.blob&.persisted?
    Image.new(kind: kind, spec: spec(kind), attachment: attachment, own: own,
              preview: own ? own_preview(kind) : nil, inherited_preview: production_preview(kind))
  end

  # Checks the file, then keeps it. Answers the AssetCheck result: when it
  # isn't ok, nothing changed and its message says why.
  def store!(kind, file)
    check = AssetCheck.call(spec(kind), file)
    return check unless check.ok?

    show.update!(KINDS.fetch(kind) => file)
    # The size, known now: the row says it before the file is analyzed.
    blob = attachment_for(kind).blob
    blob.update!(metadata: blob.metadata.merge("width" => check.width, "height" => check.height))
    check
  end

  # Back to the production's picture.
  def remove!(kind)
    attachment = attachment_for(kind)
    return false unless attachment.attached?

    attachment.purge
    show.publish_poster_change if kind == "poster"
    true
  end

  # The other dates of the show's series, soonest first.
  def series_dates
    @series_dates ||= show.recurring? ? show.recurrence_siblings.order(:date_and_time).to_a : []
  end

  # How many of the other dates already use this very file.
  def series_sharing(kind)
    attachment = attachment_for(kind)
    return 0 unless attachment.attached? && series_dates.any?

    ActiveStorage::Attachment.where(record_type: "Show", record_id: series_dates.map(&:id), name: KINDS.fetch(kind).to_s,
                                    blob_id: attachment.blob.id).count
  end

  # Puts this show's own picture on every other date of its series. They
  # share the one file, so nothing is uploaded again. Returns how many dates
  # changed.
  def copy_to_series!(kind)
    attachment = attachment_for(kind)
    return 0 unless attachment.attached?

    blob = attachment.blob
    name = KINDS.fetch(kind)
    series_dates.count do |date|
      next false if date.public_send(name).attached? && date.public_send(name).blob.id == blob.id

      date.update!(name => blob)
      true
    end
  end

  private

  def attachment_for(kind) = show.public_send(KINDS.fetch(kind))

  def own_preview(kind)
    kind == "poster" ? show.safe_poster_variant(:small) : show.safe_wide_image_variant(:small)
  end

  def production_preview(kind)
    kind == "poster" ? production.primary_poster&.safe_image_variant(:small) : production.safe_wide_image_variant(:small)
  end
end
