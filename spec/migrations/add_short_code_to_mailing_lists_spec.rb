# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261207210000_add_short_code_to_mailing_lists")

# Tim, 2026-12-07: a list's sign-up page is at /m/ and a five-character key.
# Every list that had an address before gets a new key, and keeps its old one
# so the address already handed out goes on to the new one.
RSpec.describe AddShortCodeToMailingLists do
  let(:org) { create(:organization) }

  def give_codes!
    ActiveRecord::Migration.suppress_messages { described_class.new.give_codes }
  end

  it "gives a new key to each list that had an address, and to no other" do
    main = MailingList.main_for!(org)
    kids = org.mailing_lists.create!(name: "Kids shows", kind: "group")
    never = org.mailing_lists.create!(name: "Never opened", kind: "group")
    main.update_column(:signup_key, "abcdefghij")
    kids.update_column(:signup_key, "klmnopqrst")
    was = main.reload.updated_at

    give_codes!

    codes = [ main, kids ].map { |list| list.reload.short_code }
    expect(codes).to all(match(/\A[A-Z0-9]{5}\z/))
    expect(codes.uniq.size).to eq(2)
    expect(main).to have_attributes(signup_key: "abcdefghij", updated_at: was)
    expect(never.reload.short_code).to be_nil
  end

  it "leaves a key a list already has" do
    main = MailingList.main_for!(org)
    main.update_columns(signup_key: "abcdefghij", short_code: "K7M2P")

    give_codes!

    expect(main.reload.short_code).to eq("K7M2P")
  end
end
