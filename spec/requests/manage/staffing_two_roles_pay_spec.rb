# frozen_string_literal: true

require "rails_helper"

# Miles works front of house ($20 per hour) and the bar ($13 per hour, with
# tips) on one shift. He is paid $20 per hour and the bar's tips whichever
# role the shift was scheduled as first (Tim, 2026-12-29).
RSpec.describe "Manage::Staffing pay for two roles on one shift", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }

  let!(:house) { create(:house_role, organization: org, name: "Front of house", default_hourly_rate_cents: 2000) }
  let!(:bar) { create(:house_role, organization: org, name: "Bartender", default_hourly_rate_cents: 1300) }
  let!(:security) { create(:house_role, organization: org, name: "Security", default_hourly_rate_cents: 1700) }
  let!(:tip_rule) { TipRule.create!(organization: org, enabled: true, role_shares: { bar.id.to_s => { "kind" => "equal" } }) }

  let!(:miles) { create(:person, name: "Miles Oborn") }
  let!(:member) do
    create(:organization_staff_member, organization: org, person: miles).tap do |staff|
      { house => 2000, bar => 1300, security => 1700 }.each do |role, cents|
        create(:staff_role_qualification, organization_staff_member: staff, house_role: role, hourly_rate_cents: cents)
      end
      staff.reload
    end
  end

  let(:evening) { Time.zone.local(2026, 9, 16, 18, 0) }

  def shift_as(first, *also)
    create(:shift, organization: org, house_role: first, starts_at: evening, ends_at: evening + 4.hours).tap do |shift|
      shift.shift_assignments.create!(person: miles, position: 1)
      shift.assign_additional_roles!(also.map(&:id))
    end
  end

  def hours_on(shift)
    create(:staff_time_entry, organization: org, person: miles, shift_assignment: shift.shift_assignments.first,
                              house_role: shift.house_role, started_at: shift.starts_at, ended_at: shift.ends_at)
  end

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  describe ShiftPay do
    it "pays the higher rate and the tips, in either order" do
      one = ShiftPay.for(shift_as(house, bar), member: member).result
      other = ShiftPay.for(shift_as(bar, house), member: member).result

      [ one, other ].each do |pay|
        expect(pay.rate_role).to eq(house)
        expect(pay.rate_cents).to eq(2000)
        expect(pay.tips_role).to eq(bar)
        expect(pay.words).to eq("$20.00/hr + Bartender tips")
        expect(pay.why).to eq("Front of house rate, Bartender tips")
      end
    end

    it "prices the hours and places the tips the same in either order" do
      [ shift_as(house, bar), shift_as(bar, house) ].each do |shift|
        entry = hours_on(shift)
        expect(entry.effective_house_role).to eq(house)
        expect(entry.amount_cents_for(member)).to eq(8000)
        expect(SettleUp.tip_role_id(tip_rule, shift.house_role_id, shift)).to eq(bar.id)
      end
    end

    it "goes by the organization's setting" do
      shift = shift_as(bar, house)

      org.update!(two_roles_pay: "higher_only")
      expect(ShiftPay.for(shift, member: member).result.words).to eq("$20.00/hr, no tips")

      org.update!(two_roles_pay: "lower_tips")
      expect(ShiftPay.for(shift, member: member).result.words).to eq("$13.00/hr + Bartender tips")
    end

    it "takes the highest of three roles, with tips once" do
      pay = ShiftPay.for(shift_as(security, bar, house), member: member).result
      expect(pay.rate_role).to eq(house)
      expect(pay.tips_role).to eq(bar)
    end

    it "uses what this person is paid for each role" do
      member.qualification_for(bar).update!(hourly_rate_cents: 2500)
      pay = ShiftPay.for(shift_as(house, bar), member: member.reload).result
      expect(pay.words).to eq("$25.00/hr + Bartender tips")
    end

    it "asks while the organization asks every time and nobody has chosen" do
      org.update!(two_roles_pay: "ask")
      shift = shift_as(house, bar)
      expect(ShiftPay.for(shift, member: member)).to be_needs_choice

      shift.update!(pay_choice: { "way" => "lower_tips" })
      pay = ShiftPay.for(shift, member: member)
      expect(pay).not_to be_needs_choice
      expect(pay.result.words).to eq("$13.00/hr + Bartender tips")
    end
  end

  describe "the shift window" do
    it "shows the pay for the roles ticked, before anything is saved" do
      shift = shift_as(bar)

      get manage_staffing_shift_pay_path(shift), params: { role_ids: [ house.id ] }

      expect(response.body).to include("Miles will get $20.00/hr + Bartender tips")
      expect(response.body).to include("Front of house rate, Bartender tips")
      expect(response.body).to include("$13.00/hr + Bartender tips")
      expect(response.body).to include("$20.00/hr, no tips")
      expect(response.body).to include("Another rate")
      expect(shift.reload).not_to be_doubled
    end

    it "shows nothing for a shift of one role" do
      get manage_staffing_shift_pay_path(shift_as(bar))
      expect(response.body.strip).to eq("")
    end

    it "keeps a rate the scheduler entered, marks it, and pays by it" do
      shift = shift_as(bar)

      patch manage_update_staffing_shift_path(shift), params: {
        shift: { additional_role_ids: [ "", house.id ], pay_way: "custom", pay_rate: "22.50", pay_tips: "1" }
      }

      expect(shift.reload.pay_choice).to eq("way" => "custom", "rate_cents" => 2250, "tips" => true)
      expect(hours_on(shift).amount_cents_for(member)).to eq(9000)

      get manage_staffing_shift_pay_path(shift), params: { role_ids: [ house.id ] }
      expect(response.body).to include("Miles will get $22.50/hr + Bartender tips")
      expect(response.body).to include("Changed for this shift")
    end

    it "keeps nothing when the choice is the organization's rule" do
      shift = shift_as(bar)
      patch manage_update_staffing_shift_path(shift), params: { shift: { additional_role_ids: [ "", house.id ], pay_way: "higher_tips" } }
      expect(shift.reload.pay_choice).to be_nil
    end

    it "moves the tips off the bar when the shift is paid the higher rate only" do
      shift = shift_as(bar, house)
      shift.update!(pay_choice: { "way" => "higher_only" })
      expect(SettleUp.tip_role_id(tip_rule, bar.id, shift)).to eq(house.id)
    end

    it "drops the choice when the second role is removed" do
      shift = shift_as(bar, house)
      shift.update!(pay_choice: { "way" => "lower_tips" })

      patch manage_update_staffing_shift_path(shift), params: { shift: { additional_role_ids: [ "" ] } }

      expect(shift.reload.pay_choice).to be_nil
    end

    it "does not save a second role without a choice when the organization asks every time" do
      org.update!(two_roles_pay: "ask")
      shift = shift_as(bar)

      patch manage_update_staffing_shift_path(shift), params: { shift: { additional_role_ids: [ "", house.id ] } }
      expect(shift.reload).not_to be_doubled

      patch manage_update_staffing_shift_path(shift), params: { shift: { additional_role_ids: [ "", house.id ], pay_way: "higher_tips" } }
      expect(shift.reload).to be_doubled
      expect(shift.pay_choice).to eq("way" => "higher_tips")
    end
  end

  describe "Staffing settings" do
    it "saves the organization's rule" do
      get manage_staffing_settings_section_path("pay_people")
      expect(response.body).to include("When someone works two roles on one shift")
      expect(response.body).to include("Ask every time")

      patch manage_staffing_settings_path, params: { updating_two_roles_pay: "1", two_roles_pay: "lower_tips" }
      expect(org.reload.two_roles_pay).to eq("lower_tips")
    end
  end
end
