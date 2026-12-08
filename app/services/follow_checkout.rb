# frozen_string_literal: true

# The boxes at ticket checkout that add a buyer to mailing lists (Mailing
# lists, V1.1): an organization with the setting on shows its main list's
# box, plus one for each list that collects from the production. Never at the
# door. Ticked by default unless the organization says otherwise. A course's
# sign-up page shows them too (Newsletters, step 1, item 7). On every plan
# (Newsletters, step 3): a Producer organization's course sign-ups offer its
# own list.
class FollowCheckout
  def self.boxes_for(organization, production: nil, at_door: false)
    return [] if at_door || organization.nil?

    profile = TicketingProfile.find_by(organization: organization)
    return [] unless profile&.follow_at_checkout

    production ? MailingList.for_checkout(production) : [ MailingList.main_for!(organization) ]
  end

  # The same boxes on a course's sign-up page (MailingList.for_course).
  def self.boxes_for_course(offering)
    organization = offering&.production&.organization
    return [] unless shown?(organization)

    MailingList.for_course(offering)
  end

  # Whether an organization's checkout shows boxes at all. An organization
  # that has never opened its box office settings (one that only runs
  # courses, say) has the switch as it starts: on.
  def self.shown?(organization)
    return false if organization.nil?

    TicketingProfile.find_by(organization: organization)&.follow_at_checkout != false
  end

  def self.ticked_by_default?(organization)
    TicketingProfile.find_by(organization: organization)&.follow_boxes_ticked != false
  end

  # Puts a buyer on what they ticked: the organization's own lists, and the
  # boxes its checkout offers for contractors. Someone who unsubscribed,
  # bounced, or complained is never put back on anything. Someone new to
  # the organization's own lists gets its welcome email (FollowerWelcome);
  # a tick on a contractor's box alone does not, since that person follows
  # the contractor, not this organization.
  def self.join!(follower, list_ids)
    return unless follower.subscribed?

    lists = MailingList.active.where(organization_id: follower.organization_id, id: Array(list_ids).map(&:to_i)).to_a
    own, boxes = lists.partition { |list| list.contractor_id.nil? }
    FollowerWelcome.joining(follower) { own.each { |list| list.mailing_list_memberships.find_or_create_by!(follower: follower) } } if own.any?
    boxes.each { |list| list.mailing_list_memberships.find_or_create_by!(follower: follower) }
  end

  # The ticked ones among the boxes shown.
  def self.chosen_ids(params, boxes)
    Array(params[:follow_list_ids]).map(&:to_i) & boxes.map(&:id)
  end
end
