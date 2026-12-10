# frozen_string_literal: true

# Invites a contractor's person to CocoScout: gives them a login if they have
# none (made with a password nobody knows; they choose one from the invitation
# link) and emails the organization's invitation, so they can see their
# contracts and set up how they are paid. Sending it again reuses the pending
# invitation.
#
# Shared by the contractor page's Invite button and the contract wizard, which
# sends it with a contract that goes for signature to someone with no account
# (Tim, 2026-12-10: a contractor made from the New Contract pop-up was never
# invited, because nothing sent this until someone opened the contractor page).
class ContractorInviter
  def self.call(person, organization:)
    ensure_login_for(person)
    invitation = PersonInvitation.pending.find_by(email: person.email, organization: organization) ||
                 PersonInvitation.create!(email: person.email, organization: organization)
    Manage::PersonMailer.person_invitation(invitation).deliver_later
    invitation
  end

  def self.ensure_login_for(person)
    return if person.user.present?

    user = User.find_by(email_address: person.email.downcase) ||
           User.create_unclaimed!(email_address: person.email.downcase)
    person.update!(user: user)
  end
end
