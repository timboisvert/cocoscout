# frozen_string_literal: true

# Looks for a venue or room that a new (or corrected) one might be the same
# as, and notifies CocoScout of any it finds.
class VenueLookalikesJob < ApplicationJob
  queue_as :default

  def perform(kind, id)
    record = VenueLookalike.record_class(kind).find_by(id: id) or return
    found = VenueLookalike.look_for(record)
    SuperadminNotices.lookalikes_found(found) if found.any?
  end
end
