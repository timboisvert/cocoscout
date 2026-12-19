# frozen_string_literal: true

module Manage
  # Sends the audition's Notify window (1.5.3): the ticked people, one
  # message each. The window itself is on the People section.
  class AuditionNotifyController < Manage::ManageController
    include AuditionPage

    before_action :ensure_can_change_audition

    def show
      redirect_to manage_audition_path(@audition)
    end

    def create
      notify = AuditionNotify.new(@audition)
      texts = params.fetch(:texts, {}).permit(*AuditionNotify::GROUPS.keys).to_h
      texts = texts.reject { |group, words| words.to_s.squish == AuditionNotify.text_for(group).squish }
      count = notify.deliver!(Array(params[:keys]), sender: Current.user, texts: texts)
      notice = count.zero? ? "Nobody was notified." : "#{helpers.pluralize(count, 'person')} notified."
      redirect_to manage_audition_path(@audition), notice: notice, status: :see_other
    end
  end
end
