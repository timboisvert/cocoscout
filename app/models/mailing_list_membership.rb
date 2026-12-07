# frozen_string_literal: true

# A follower on a list.
class MailingListMembership < ApplicationRecord
  belongs_to :mailing_list
  belongs_to :follower

  validates :follower_id, uniqueness: { scope: :mailing_list_id }
  validate :same_organization

  # Someone joined a list that is shared through a contract: the Pro
  # organizations it's shared with get them too (SharedFollowers).
  after_create_commit { SharedFollowersSyncJob.perform_later(mailing_list_id) if mailing_list&.shared? }
  # A contractor's list reached its first follower or a milestone: the
  # contractor's side is notified (ContractMailingLists).
  after_create_commit { ContractMailingLists.after_join(mailing_list) if mailing_list&.for_contractor? }
  # The organization's servers hear about new followers (Webhooks, the API).
  # Not a tick on a contractor's box (that person follows the contractor,
  # not this organization), and not the ones another organization's ticket
  # sales brought: those are for use on CocoScout and never leave it
  # (SharedFollowers).
  after_create_commit do
    next if mailing_list&.for_contractor? || mailing_list&.received? || follower&.through_others_only?

    Webhooks.safely("follower.added") do
      Webhooks.publish(follower.organization, "follower.added") { { follower: Api::Presenters.follower(follower), mailing_list_id: mailing_list_id } }
    end
  end

  private

  def same_organization
    return if mailing_list.nil? || follower.nil?

    errors.add(:follower, "isn't this organization's") unless follower.organization_id == mailing_list.organization_id
  end
end
