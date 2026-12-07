# frozen_string_literal: true

# Once a day, each segment's record is brought up to date (SegmentRecord):
# who joined and who left since the day before, and the day's size. One
# segment that fails is logged and the rest go on.
class SegmentDailyRecordJob < ApplicationJob
  queue_as :default

  def perform
    Segment.includes(:organization).find_each do |segment|
      SegmentRecord.take!(segment)
    rescue StandardError => e
      Rails.logger.error("[SegmentDailyRecordJob] segment #{segment.id}: #{e.class}: #{e.message}")
    end
  end
end
