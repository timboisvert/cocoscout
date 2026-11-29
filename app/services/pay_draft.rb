# frozen_string_literal: true

# Server-side draft for the staff Pay People form. Stores an opaque JSON blob
# (managed by the client) in the cache, keyed per ORGANIZATION — the in-progress
# pay run belongs to the org, not to whoever happens to be typing, so co-owners
# and managers all see and continue the same draft. Survives navigation and
# reloads; cleared once the run is submitted. Last write wins if two managers
# edit at once (autosave is debounced per keystroke, so this converges fast).
module PayDraft
  # Long-lived on purpose: a pay run is often built up across a whole pay
  # period (pull hours Friday, add tips Monday, pay the following week).
  # Every autosave rewrites the entry, so this is 30 days from the last touch.
  TTL = 30.days

  module_function

  def cache_key(organization)
    "staff_pay_draft:org:#{organization.id}"
  end

  def cleared_key(organization)
    "staff_pay_draft_cleared:org:#{organization.id}"
  end

  # The draft as the page restores it: every tips day a real date, and
  # without the days pulled from Settle up whose share is no longer waiting
  # (PulledTips), so nothing already on a run can be added to another.
  def read(organization)
    blob = Rails.cache.read(cache_key(organization))
    return blob if blob.blank?

    data = JSON.parse(blob)
    return blob unless data.is_a?(Hash) && data["lines"].is_a?(Hash)

    lines, = PulledTips.clean(data["lines"], organization)
    lines == data["lines"] ? blob : JSON.generate(data.merge("lines" => lines))
  rescue JSON::ParserError
    blob
  end

  # rendered_at: when the page that is saving was drawn. A save from a page
  # drawn before the draft was last cleared is that page's old lines, the
  # ones just added to a run: the page saves 0.8 seconds after the last
  # change, and that save could land after the run was added and put
  # everything just paid back in the draft (Tim, 2026-11-28). It is dropped.
  def write(organization, blob, rendered_at: nil)
    return false if stale?(organization, rendered_at)

    Rails.cache.write(cache_key(organization), blob.to_s, expires_in: TTL)
  end

  def clear(organization)
    Rails.cache.delete(cache_key(organization))
    Rails.cache.write(cleared_key(organization), Time.current.to_f, expires_in: TTL)
  end

  def stale?(organization, rendered_at)
    cleared = Rails.cache.read(cleared_key(organization))
    cleared.present? && rendered_at.present? && rendered_at.to_f < cleared.to_f
  end
end
