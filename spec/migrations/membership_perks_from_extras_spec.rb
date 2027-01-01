# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20270101200000_membership_perks_from_extras")

# 1.7, Memberships → Perks: a perk from each distinct line of every
# level's extras, joined to the levels that had it.
RSpec.describe MembershipPerksFromExtras do
  let(:org) { create(:organization, :pro) }
  let(:other) { create(:organization, :pro) }

  def level(organization, name, position, extras)
    organization.ticket_membership_levels.create!(name: name, position: position).tap { |level| level.update_column(:extras, extras) }
  end

  it "makes one perk per distinct line, in the order they first appear, and joins it to the levels that had it" do
    club = level(org, "Garter Club", 1, "A drink at every show\n  A seat held until 15 minutes before \n\n")
    inner = level(org, "Inner Circle", 2, "Two guest tickets each year\na drink at every show")
    friend = level(org, "Friend", 0, nil)
    theirs = level(other, "Theirs", 1, "A drink at every show")

    ActiveRecord::Migration.suppress_messages { described_class.new.up }

    expect(org.ticket_membership_perks.in_order.pluck(:name)).to eq([ "A drink at every show", "A seat held until 15 minutes before", "Two guest tickets each year" ])
    expect(club.reload.extras_list).to eq([ "A drink at every show", "A seat held until 15 minutes before" ])
    expect(inner.reload.extras_list).to eq([ "A drink at every show", "Two guest tickets each year" ])
    expect(friend.reload.own_perks).to be_empty
    expect(other.ticket_membership_perks.pluck(:name)).to eq([ "A drink at every show" ])
    expect(theirs.reload.own_perks.first.organization_id).to eq(other.id)
    # The text it came from stays until a later release drops it.
    expect(club.extras).to include("A seat held until 15 minutes before")

    # Run again, it makes nothing new.
    expect { ActiveRecord::Migration.suppress_messages { described_class.new.up } }
      .not_to change { [ TicketMembershipPerk.count, TicketMembershipLevelPerk.count ] }
  end
end
