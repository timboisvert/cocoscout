# frozen_string_literal: true

# Someone who asked to hear from an organization (Mailing lists, V1.1). One
# row per person per organization: each organization keeps its own copy, with
# its own consent, unsubscribe state and history. Never "fan" or
# "subscriber" (Tim, 2026-10-23).
class Follower < ApplicationRecord
  STATUSES = %w[subscribed unsubscribed bounced complained].freeze

  belongs_to :organization
  belongs_to :person, optional: true
  has_many :follower_sources, dependent: :destroy
  has_many :mailing_list_memberships, dependent: :destroy
  has_many :mailing_lists, through: :mailing_list_memberships

  # The organization's servers hear about unsubscribes (Webhooks, the API).
  # Not for someone another organization's ticket sales brought: those
  # followers never leave CocoScout (through_others_only).
  after_update_commit if: -> { saved_change_to_status? && status == "unsubscribed" && !through_others_only? } do
    Webhooks.safely("follower.unsubscribed") { Webhooks.publish(organization, "follower.unsubscribed") { { follower: Api::Presenters.follower(self) } } }
  end
  has_many :follower_email_deliveries, dependent: :destroy

  normalizes :email, with: ->(email) { email.to_s.strip.downcase }
  normalizes :name, with: ->(name) { name.to_s.squish.presence }

  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }, uniqueness: { scope: :organization_id }
  validates :status, inclusion: { in: STATUSES }

  before_validation :ensure_unsubscribe_token
  before_create :link_person

  scope :subscribed, -> { where(status: "subscribed") }
  scope :not_suppressed, -> { where.not(email: EmailSuppression.select(:email)) }
  # Who an email can go to: still following and never bounced or complained anywhere.
  scope :emailable, -> { subscribed.not_suppressed }
  # On one of their organization's own lists (never only a contractor's box).
  scope :following, lambda {
    where(id: MailingListMembership.joins(:mailing_list).merge(MailingList.own).where("mailing_lists.organization_id = followers.organization_id")
                                   .select(:follower_id))
  }
  # Here only because another organization's ticket sales shared them
  # (SharedFollowers.sync!, source kind "shared"), and never added any other
  # way. They are for use on CocoScout (Tim, 2026-12-06): written to from
  # here, and left out of every download, export, connected tool and
  # webhook, with their address partly hidden on screen. Someone the
  # organization also added itself is its own, and downloadable.
  scope :through_others_only, lambda {
    where(id: FollowerSource.where(kind: "shared").select(:follower_id))
      .where.not(id: FollowerSource.where.not(kind: "shared").select(:follower_id))
  }
  scope :downloadable, -> { where.not(id: Follower.unscoped.through_others_only.select(:id)) }

  def subscribed? = status == "subscribed"

  # On one of the organization's own lists: that is what following it means.
  # A tick on a contractor's box at its checkout is not (the person follows
  # the contractor), so those memberships never count here.
  def own_memberships
    mailing_list_memberships.where(mailing_list_id: MailingList.own.where(organization_id: organization_id).select(:id))
  end

  def following? = own_memberships.exists?

  def emailable?
    subscribed? && !EmailSuppression.suppressed?(email)
  end

  def through_others_only?
    kinds = follower_sources.map(&:kind)
    kinds.include?("shared") && kinds.all?("shared")
  end

  # The address as the organization's people see it: its own followers in
  # full, the ones through another organization's ticket sales partly hidden.
  def shown_email
    through_others_only? ? SharedFollowers.hide(email) : email
  end

  def first_name
    name.to_s.split.first
  end

  def display_name
    name.presence || shown_email
  end

  def unsubscribe!
    return if status == "unsubscribed"

    update!(status: "unsubscribed", unsubscribed_at: Time.current)
  end

  def resubscribe!
    update!(status: "subscribed", unsubscribed_at: nil)
  end

  # The organization's follower for an email address, made if it's new. A
  # name fills in only when we didn't have one.
  # consented: false for a buyer who ticked nothing (we keep what they
  # bought, but they never agreed to hear from anyone).
  def self.for!(organization, email, name: nil, consented: true)
    follower = organization.followers.find_or_initialize_by(email: email.to_s.strip.downcase)
    follower.name = name if follower.name.blank? && name.present?
    follower.consented_at ||= Time.current if consented
    follower.save! if follower.changed?
    follower
  rescue ActiveRecord::RecordNotUnique
    organization.followers.find_by!(email: email.to_s.strip.downcase)
  end

  private

  def ensure_unsubscribe_token
    self.unsubscribe_token ||= SecureRandom.urlsafe_base64(24)
  end

  # A follower whose email belongs to someone in the organization wears the
  # CocoScout badge.
  def link_person
    return if person_id.present?

    self.person = organization.people.where("LOWER(people.email) = ?", email).order(Arel.sql("people.user_id IS NULL")).first
  end
end
