# frozen_string_literal: true

# The email that carries a gift certificate the organization issued (1.7),
# with its front's words: PROMOTIONAL and any expiry date. Reads
# content_templates, a table from long before; ensure! adds only the
# template that's missing.
class SeedGiftCertificatePromotionalTemplate < ActiveRecord::Migration[8.1]
  def up = GiftCertificateTemplates.ensure!
  def down; end
end
