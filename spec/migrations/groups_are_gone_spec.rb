# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261215000000_groups_are_gone")

# The release that stops using groups empties their tables and leaves the
# tables, since the servers still run the release before it while this runs.
RSpec.describe GroupsAreGone do
  let(:connection) { ActiveRecord::Base.connection }
  let(:person) { create(:person) }

  def rows(table) = connection.select_value("SELECT COUNT(*) FROM #{table}").to_i
  def run! = ActiveRecord::Migration.suppress_messages { described_class.new.up }

  before do
    connection.execute("INSERT INTO groups (name, email, public_key, created_at, updated_at) VALUES ('The Trio', 'trio@example.com', 'thetrio', NOW(), NOW())")
    connection.execute("INSERT INTO group_memberships (group_id, person_id, created_at, updated_at) SELECT id, #{person.id}, NOW(), NOW() FROM groups")
  end

  it "empties the tables and leaves them, and the person can then be deleted" do
    run!

    expect(described_class::TABLES.map { |table| rows(table) }).to all(eq(0))
    expect { person.destroy! }.not_to raise_error
  end

  it "stops and removes nothing while a row somewhere names a group" do
    connection.execute("INSERT INTO profile_headshots (profileable_type, profileable_id, created_at, updated_at) VALUES ('Group', 1, NOW(), NOW())")

    expect { run! }.to raise_error(ActiveRecord::MigrationError, /profile_headshots\.profileable_type: 1/)
    expect(rows("groups")).to eq(1)
  end
end
