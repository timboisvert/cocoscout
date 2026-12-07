# frozen_string_literal: true

# Superadmin, Newsletters: what keeps CocoScout's sending address clean now
# that every organization can send (NewsletterGuards). An organization's
# first email to more than 200 people it added by hand waits here until a
# superadmin lets it send or sends it back with a note; an organization whose
# sending paused itself is switched back on here.
#
#   /superadmin/newsletters
module Superadmin
  class NewslettersController < FinancesController
    def index
      @waiting = FollowerEmail.waiting_for_a_look.includes(:organization, :held_by).to_a.map do |email|
        recipients = email.audience.recipients
        hand = NewsletterGuards.hand_added(recipients)
        { email: email, people: recipients.count, hand_added: hand.count,
          sent_before: email.organization.follower_emails.where.not(sent_at: nil).count }
      end
      @paused = Organization.where.not(newsletters_paused_at: nil).order(:newsletters_paused_at).to_a
    end

    def let_send
      email = FollowerEmail.waiting_for_a_look.find(params[:id])
      result = NewsletterGuards.let_send!(email, by: Current.user)
      name = email.organization.name
      notice = case result
      when :sent then "It is sending, and #{name} is notified."
      when :scheduled then "It will send at the time #{name} set, and they are notified."
      else "It couldn't send by itself, so it is back in #{name}'s drafts, ready to send. They are notified why."
      end
      redirect_to newsletters_waiting_path, notice: notice
    end

    def send_back
      email = FollowerEmail.waiting_for_a_look.find(params[:id])
      NewsletterGuards.send_back!(email, by: Current.user, note: params[:note])
      redirect_to newsletters_waiting_path, notice: "It is back in #{email.organization.name}'s drafts, and they are notified with your note."
    end

    def resume
      organization = Organization.find(params[:organization_id])
      NewsletterGuards.resume!(organization, by: Current.user)
      redirect_to newsletters_waiting_path, notice: "#{organization.name} can send again, and its managers are notified."
    end
  end
end
