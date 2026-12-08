# frozen_string_literal: true

# The move of every contractor's mailing list into the contractor's own
# organization (Tim, 2026-12-07: "it's their list, it should be their list
# on their account... if it's not there on their organization, it should be
# moved over there and... we should be feeding it").
#
# Before, a seller kept a list for each contractor on its own Newsletters
# page, and a copy of it ("From <seller>") was kept in the contractor's
# organization. From this release the code already treats the seller's row
# as a box at its checkout and nothing more (Organization#contractor_boxes),
# so nobody is deleted and nothing here changes what a seller holds. The
# pass does what is left:
#
#   1. Every box is shared with its contractor (a seller could keep one to
#      itself before; the list is the contractor's now).
#   2. Each copy is folded into the contractor's organization's main list:
#      the people on it join the main list, and where they joined is
#      re-pointed at the seller's box. A copy no email names is removed; one
#      that only sent emails name is archived, so their reports keep its
#      name; one that an email still to go names is kept as an ordinary list
#      of that organization's, so that email goes to the same people.
#   3. Every contractor's organization is fed once more (SharedFollowers.sync!).
#
# Safe to run again. `plan` writes nothing.
class NewslettersListsMove
  BoxRow = Struct.new(:list, :seller, :contractor_name, :theirs, :joined, :only_this_box, :was_unshared, :unsent_emails, keyword_init: true)
  CopyRow = Struct.new(:list, :organization, :seller, :people, :sent_emails, :unsent_emails, keyword_init: true) do
    # What the pass does with the copy once its people are on the main list.
    def outcome
      return :kept_as_a_list if unsent_emails.any?

      sent_emails.any? ? :archived : :removed
    end
  end
  Result = Struct.new(:boxes, :copies, :shared_now, :joined_main, :removed, :archived, :kept, :fed, keyword_init: true)

  class << self
    def boxes
      MailingList.boxes.where(source_list_id: nil).includes(:organization, :contractor).order(:organization_id, :id)
    end

    def copies
      MailingList.where.not(source_list_id: nil).includes(:organization, source_list: :organization).order(:organization_id, :id)
    end

    # What a seller's box looks like today, and what the seller gives up.
    def box_rows
      boxes.map do |list|
        members = SharedFollowers.box_memberships(list)
        own_lists = MailingList.own.active.where(organization_id: list.organization_id).select(:id)
        elsewhere = MailingListMembership.where(mailing_list_id: own_lists).select(:follower_id)
        BoxRow.new(list: list, seller: list.organization, contractor_name: list.contractor_display_name,
                   theirs: ContractMailingLists.contractor_organization(list), joined: members.count,
                   only_this_box: members.where.not(follower_id: elsewhere).count, was_unshared: !list.shared_with_contractor,
                   unsent_emails: emails_naming(list.organization, list.id).where(status: %w[draft scheduled]).to_a)
      end
    end

    def copy_rows
      copies.map do |list|
        named = emails_naming(list.organization, list.id)
        CopyRow.new(list: list, organization: list.organization, seller: list.source_list&.organization,
                    people: list.mailing_list_memberships.count, sent_emails: named.where(status: %w[sending sent]).to_a,
                    unsent_emails: named.where(status: %w[draft scheduled]).to_a)
      end
    end

    # The emails whose "To" or "Leave out" names a list.
    def emails_naming(organization, list_id)
      organization.follower_emails.where(
        "targets -> 'list_ids' @> :n OR targets -> 'list_ids' @> :s OR targets -> 'exclude_list_ids' @> :n OR targets -> 'exclude_list_ids' @> :s",
        n: [ list_id ].to_json, s: [ list_id.to_s ].to_json
      )
    end

    def run!
      box_rows = self.box_rows
      copy_rows = self.copy_rows
      result = Result.new(boxes: box_rows, copies: copy_rows, shared_now: 0, joined_main: 0, removed: 0, archived: 0, kept: 0, fed: 0)

      box_rows.select(&:was_unshared).each do |row|
        row.list.update_columns(shared_with_contractor: true, updated_at: Time.current)
        result.shared_now += 1
      end

      copy_rows.each do |row|
        MailingList.transaction do
          result.joined_main += fold!(row.list)
          case row.outcome
          when :removed
            row.list.destroy!
            result.removed += 1
          when :archived
            row.list.update_columns(archived_at: row.list.archived_at || Time.current, updated_at: Time.current)
            result.archived += 1
          else
            # An ordinary list of theirs from here on: nothing feeds it.
            row.list.update_columns(source_list_id: nil, updated_at: Time.current)
            result.kept += 1
          end
        end
      end

      fed_organizations.find_each { |organization| result.fed += SharedFollowers.sync!(organization) }
      result
    end

    private

    # Puts everyone on a copy onto its organization's main list, with no
    # callbacks (nobody is new: no welcome email, no word to the
    # organization's servers), and re-points where they joined at the
    # seller's box. Returns how many joined the main list.
    def fold!(copy)
      main = MailingList.main_for!(copy.organization)
      now = Time.current
      follower_ids = copy.mailing_list_memberships.pluck(:follower_id)
      have = main.mailing_list_memberships.where(follower_id: follower_ids).pluck(:follower_id).to_set
      rows = (follower_ids - have.to_a).map { |id| { mailing_list_id: main.id, follower_id: id, created_at: now, updated_at: now } }
      MailingListMembership.insert_all(rows, unique_by: :index_mailing_list_memberships_unique) if rows.any?
      FollowerSource.where(kind: "shared", mailing_list_id: copy.id).update_all(mailing_list_id: copy.source_list_id) if copy.source_list_id
      rows.size
    end

    # Every organization a box is shared with.
    def fed_organizations
      Organization.where(id: ContractConnection.connected.where(contract_id: Contract.where(contractor_id: boxes.select(:contractor_id)).select(:id))
                                               .select(:linked_organization_id))
    end
  end
end
