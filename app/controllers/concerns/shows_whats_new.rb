# frozen_string_literal: true

# What's new on Home, in both modes: the newest item's card for that side
# (shared/whats_new). The megaphone beside Messages opens the list.
module ShowsWhatsNew
  private

  def set_whats_new(audience)
    whats_new = WhatsNew.new(Current.user, audience: audience, marking: !impersonating?)
    @whats_new_card = whats_new.card
    whats_new.see!(@whats_new_card) if @whats_new_card
  end
end
