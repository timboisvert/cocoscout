# frozen_string_literal: true

# What's new on Home, in both modes: the button beside the title and the
# newest item's card (shared/whats_new).
module ShowsWhatsNew
  private

  def set_whats_new(audience)
    @whats_new = WhatsNew.new(Current.user, audience: audience, marking: !impersonating?)
    @whats_new_card = @whats_new.card
    @whats_new.see!(@whats_new_card) if @whats_new_card
  end
end
