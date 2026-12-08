# frozen_string_literal: true

# A write sent with an Idempotency-Key header, and the answer it got. The same
# key with the same request gets that answer again for a day, so a tool that
# retries a sale never sells twice. The same key with a different request is
# refused.
class IdempotencyKey < ApplicationRecord
  KEEP = 24.hours

  belongs_to :api_key

  validates :key, presence: true, length: { maximum: 255 }
end
