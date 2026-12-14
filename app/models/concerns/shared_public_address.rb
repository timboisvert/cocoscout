# frozen_string_literal: true

# People, groups, and productions share one run of public addresses
# (cocoscout.com/<address>). Each model's own uniqueness check only looks at
# its own kind, and the page's "is it available?" check
# (PublicKeyService.validate) is asked before a save, never during one. So
# the save itself refuses an address another kind holds, whichever way the
# save was reached.
#
# Only when the address is changing, so a record that already shares an
# address (none does today) can still save its other fields.
module SharedPublicAddress
  extend ActiveSupport::Concern

  included do
    validate :public_key_free_across_kinds, if: :will_save_change_to_public_key?
  end

  private

  def public_key_free_across_kinds
    errors.add(:public_key, "has already been taken") if PublicKeyService.taken_by_another_kind?(self)
  end
end
