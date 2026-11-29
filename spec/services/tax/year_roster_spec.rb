# frozen_string_literal: true

require "rails_helper"

# Everyone an organization paid in a year, sorted by who needs a 1099 (Tim,
# 2026-11-28): the list behind Money → Taxes.
RSpec.describe Tax::YearRoster, type: :service do
  let(:org) { create(:organization, :pro) }
  let(:year) { 2026 }

  def person_named(name, user: true)
    create(:person, name: name, email: "#{name.parameterize}@example.com", user: (user ? create(:user) : nil))
  end

  def result(person, kinds)
    total = kinds.values.sum
    Tax::YearEarnings::Result.new(person_id: person.id, paid_cents: total, reimbursement_cents: 0, onchain_cents: total,
                                  offline_cents: 0, onchain_return_cents: 0, kind_cents: kinds)
  end

  let(:both) { person_named("Sam Both") }          # staff and performer, over only together
  let(:performer) { person_named("Thea Performer") } # over, no W-9
  let(:corp) { person_named("Carded Corp") }        # over, but a corporation
  let(:near) { person_named("Noor Near") }          # close
  let(:small) { person_named("Sid Small", user: false) }
  let(:zero) { person_named("Zed Zero") }
  let!(:member) { create(:organization_staff_member, organization: org, person: both, first_name: "Sam", last_name: "Both", w9_requested_at: Time.zone.local(2026, 3, 1)) }
  let!(:both_w9) { create(:w9_submission, organization: org, person: both, organization_staff_member: member) }
  let!(:corp_w9) { create(:w9_submission, organization: org, person: corp, tax_classification: "c_corporation") }

  before do
    W9Request.create!(organization: org, person: performer, requested_at: Time.zone.local(2026, 11, 2), last_reminded_at: Time.zone.local(2026, 11, 9))
    allow(Tax::YearEarnings).to receive(:for).with(org, year).and_return(
      both.id => result(both, staff: 1_400_00, show: 1_200_00),
      performer.id => result(performer, show: 7_200_00),
      corp.id => result(corp, contract: 9_000_00),
      near.id => result(near, show: 1_200_00, instructor: 300_00),
      small.id => result(small, show: 150_00),
      zero.id => result(zero, show: 0)
    )
  end

  subject(:roster) { described_class.new(org, year) }

  it "lists everyone paid more than nothing, largest first, each with what they were paid as" do
    expect(roster.rows.map(&:display_name)).to eq([ "Carded Corp", "Thea Performer", "Sam Both", "Noor Near", "Sid Small" ])
    row = roster.row_for(both.id)
    expect(row).to have_attributes(staff_member: member, total_cents: 2_600_00, kinds: %i[staff show], w9: both_w9, group: :needs)
    expect(row.kind_cents).to eq(staff: 1_400_00, show: 1_200_00)
    expect(roster.row_for(zero.id)).to be_nil
  end

  it "sorts people by whether they need a 1099: missing W-9s first, corporations and small amounts apart" do
    expect(roster.threshold_cents).to eq(2_000_00)
    expect(roster.close_from_cents).to eq(1_000_00)
    expect(roster.needs.map(&:display_name)).to eq([ "Thea Performer", "Sam Both" ])
    expect(roster.close.map(&:display_name)).to eq([ "Noor Near" ])
    expect(roster.none.map { |row| [ row.display_name, row.none_reason ] }).to eq([ [ "Carded Corp", :corporation ], [ "Sid Small", :under ] ])
  end

  it "carries each person's W-9 request, from Staffing for staff and from the daily check for everyone else" do
    expect(roster.row_for(both.id).w9_requested_at).to eq(Time.zone.local(2026, 3, 1))
    expect(roster.row_for(performer.id)).to have_attributes(w9_requested_at: Time.zone.local(2026, 11, 2), w9_last_reminded_at: Time.zone.local(2026, 11, 9), requestable?: true)
    # No account, so nothing to request a W-9 through.
    expect(roster.row_for(small.id).requestable?).to be(false)
  end

  it "counts a person in every class they were paid as, and once in the totals" do
    summary = roster.class_summary.index_by { |c| c[:kind] }
    expect(summary.keys).to eq(%i[staff show contract instructor])
    expect(summary[:staff]).to include(label: "Staff", paid: 1, need: 1, w9_on_file: 1, close: 0)
    expect(summary[:show]).to include(label: "Performers", paid: 4, need: 2, w9_on_file: 1, close: 1)
    expect(summary[:contract]).to include(label: "Contract people", paid: 1, need: 0, w9_on_file: 0, close: 0)
    expect(summary[:instructor]).to include(label: "Instructors", paid: 1, need: 0, w9_on_file: 0, close: 1)
    expect(roster.totals).to eq(paid: 5, need: 2, need_cents: 9_800_00, w9_on_file: 1, close: 1)
  end

  it "keeps a person with a 1099 among the people who need one, whatever they were paid" do
    form = create(:tax_form_1099, organization: org, person: small, tax_year: year, nec_box1_cents: 150_00)
    create(:tax_form_1099, organization: org, person: near, tax_year: year, status: "void")
    create(:tax_form_1099, organization: org, person: near, tax_year: year - 1)

    expect(roster.row_for(small.id)).to have_attributes(form: form, group: :needs)
    expect(roster.row_for(near.id)).to have_attributes(form: nil, group: :close)
  end
end
