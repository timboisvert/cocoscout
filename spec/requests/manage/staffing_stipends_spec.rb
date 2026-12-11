# frozen_string_literal: true

require "rails_helper"

# Stipends (Tim, 2026-12-11), from the screens: turned on in Staffing
# settings with their rules, set up for someone on staff with only the
# options the rules offer, changed, paused, and ended; reports sent from My
# Payments and approved; every page renders; off, nothing shows.
RSpec.describe "Manage::Staffing stipends", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner, name: "Stars & Garters") }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:andie) { create(:person, name: "Andie Nash", user: create(:user, password: password)) }
  let!(:member) { create(:organization_staff_member, organization: org, person: andie) }

  def sign_in(user) = post(handle_signin_path, params: { email_address: user.email_address, password: password })

  before { sign_in(owner) }

  def turn_on!(offered: {}, defaults: {})
    patch manage_staffing_settings_path, params: { updating_stipends: "1", stipends_enabled: "1",
                                                   stipend_rules: { offered: offered, default: defaults } }
    org.reload
  end

  def set_up!(**attrs)
    post manage_staffing_stipends_path, params: { stipend: { person_id: andie.id, title: "Marketing", amount: "1,000",
                                                             starts_on: "2026-12-01", ends: "never" }.merge(attrs) }
    org.stipends.order(:id).last
  end

  it "hides everything while stipends are off" do
    get manage_staffing_index_path
    expect(response.body).not_to include("Fixed pay on a schedule")
    get manage_edit_staffing_staff_path(member)
    expect(response.body).not_to include(">Stipend<")
    get manage_staffing_stipends_path
    expect(response).to redirect_to(manage_staffing_settings_section_path(section: "stipends"))
  end

  it "turns stipends on with their rules, and renders the settings" do
    get manage_staffing_settings_section_path(section: "stipends")
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Use stipends", "How often", "Offered", "Default")

    turn_on!(offered: { frequency: %w[monthly times_monthly], pays_for: %w[worked] }, defaults: { frequency: "times_monthly" })
    rules = StipendRules.for(org)
    expect(org.stipends_enabled?).to be(true)
    expect(rules.offered("frequency")).to eq(%w[monthly times_monthly])
    expect(rules.default("frequency")).to eq("times_monthly")
    expect(rules.fixed?("pays_for")).to be(true)

    get manage_staffing_index_path
    expect(response.body).to include("Stipends")
  end

  it "sets one up offering only what the rules offer, and keeps the rest to the rules" do
    turn_on!(offered: { frequency: %w[monthly times_monthly], pays_for: %w[worked] }, defaults: { frequency: "times_monthly" })
    get manage_new_staffing_stipend_path(person_id: andie.id)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("stipend_frequency_times_monthly", "Set by your Stipend settings")
    expect(response.body).not_to include("stipend_frequency_weekly")

    travel_to(Date.new(2026, 12, 1)) do
      s = set_up!(frequency: "weekly", pays_for: "ahead", times_days: "1, 8, 15, 22")
      expect(s.frequency).to eq("times_monthly") # weekly isn't offered: the default
      expect(s.pays_for).to eq("worked")
      expect(s.pay_days).to eq([ 1, 8, 15, 22 ])
      expect(s.amount_cents).to eq(100_000)
      expect(s.payments.pay.order(:pay_on).first.amount_cents).to eq(25_000)
      expect(Notification.where(user: andie.user).last.kind).to eq("stipend_started")

      get manage_staffing_stipend_path(s)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Andie Nash", "$1,000.00 per month", "Change the amount", "End the stipend")
      get manage_staffing_stipends_path
      expect(response.body).to include("Andie Nash", "Marketing")
      get manage_edit_staffing_stipend_path(s)
      expect(response).to have_http_status(:ok)
      get manage_edit_staffing_staff_path(member)
      expect(response.body).to include("Set up another stipend")
    end
  end

  it "changes the amount from a date, pauses, resumes, and ends" do
    turn_on!
    travel_to(Date.new(2026, 12, 1)) do
      s = set_up!(frequency: "monthly", monthly_day: "1", pays_for: "worked", report: "none")
      post manage_amount_staffing_stipend_path(s), params: { amount: "1200", effective_on: "2027-01-01" }
      expect(s.payments.pay.order(:pay_on).pluck(:amount_cents)).to eq([ 100_000, 120_000 ])

      post manage_pause_staffing_stipend_path(s), params: { paused_from: "2026-12-16", until: "date", paused_until: "2026-12-31" }
      expect(s.payments.pay.order(:pay_on).first.amount_cents).to eq(48_387)
      post manage_resume_staffing_stipend_path(s)
      expect(s.reload.paused_from).to be_nil

      post manage_end_staffing_stipend_path(s), params: { ends_on: "2026-12-31" }
      expect(s.reload.ends_on).to eq(Date.new(2026, 12, 31))
      expect(s.payments.pay.count).to eq(1)
    end
  end

  it "skips a payment, undoes it, and changes one payment's amount" do
    turn_on!
    travel_to(Date.new(2026, 12, 1)) do
      s = set_up!(frequency: "monthly", report: "none")
      payment = s.payments.pay.order(:pay_on).first
      patch manage_skip_staffing_stipend_payment_path(payment), params: { settle: "skipped", note: "Away" }
      expect(payment.reload.status).to eq("skipped")
      patch manage_restore_staffing_stipend_payment_path(payment)
      expect(payment.reload.status).to eq("upcoming")
      patch manage_skip_staffing_stipend_payment_path(payment), params: { settle: "paid_offline" }
      expect(payment.reload.status).to eq("paid_offline")
      patch manage_restore_staffing_stipend_payment_path(payment)
      patch manage_amount_staffing_stipend_payment_path(payment), params: { amount: "900" }
      expect(payment.reload).to have_attributes(amount_cents: 90_000, amount_set_by_hand: true)
    end
  end

  it "takes the report from My Payments, and pays it once approved" do
    turn_on!
    s = travel_to(Date.new(2026, 12, 1)) { set_up!(frequency: "monthly", report: "hours", approval: "required") }
    payment = s.payments.pay.order(:pay_on).first
    travel_to(Date.new(2026, 12, 31)) { StipendsDailyJob.run_for(org, on: Date.current) }
    expect(payment.reload.report_requested_at).to be_present

    travel_to(Date.new(2026, 12, 31)) do
      sign_in(andie.user)
      get my_payments_path
      expect(response.body).to include("Send your report for December 2026", "Stars &amp; Garters: Marketing")
      get my_stipend_report_path(payment)
      expect(response).to have_http_status(:ok)
      patch my_stipend_report_path(payment), params: { report_note: "Posts and the newsletter." }
      expect(response).to have_http_status(:unprocessable_content) # hours are asked for
      patch my_stipend_report_path(payment), params: { report_note: "Posts and the newsletter.", report_hours: "12" }
      expect(response).to redirect_to(my_payments_path)
      expect(payment.reload).to have_attributes(report_hours: 12, reported_at: be_present)
    end

    travel_to(Date.new(2027, 1, 1)) do
      sign_in(owner)
      get manage_staffing_timesheets_path
      expect(response.body).to include("Reports to approve", "Posts and the newsletter.")
      get manage_money_index_path
      expect(response.body).to include("Andie Nash", "Stipend")
      patch manage_approve_staffing_stipend_payment_path(payment)
      expect(payment.reload.approved_at).to be_present
      expect(payment.reload.state).to eq(:on_run)
    end
  end

  it "requests a report right away when a stipend starts before a period that is already over, and shows it on My Home" do
    turn_on!
    s = travel_to(Time.zone.local(2026, 12, 11, 15)) do
      set_up!(frequency: "monthly", monthly_day: "1", pays_for: "worked", report: "note", approval: "required", starts_on: "2026-11-01")
    end
    november = s.payments.pay.find_by(period_starts_on: Date.new(2026, 11, 1))
    expect(november.report_requested_at).to be_present
    expect(Notification.where(kind: "stipend_report_requested", user_id: andie.user.id).count).to eq(1)
    expect(StipendNotices.report_line(s)).to start_with("At the end of each month, you send a short report")
    expect(ContentTemplate.find_by(key: "stipend_started").body).to include("{{report_line}}")

    travel_to(Time.zone.local(2026, 12, 11, 16)) do
      sign_in(andie.user)
      get my_dashboard_path
      expect(response.body).to include("Send your report for November 2026", "Write the report")
      get my_payments_path
      expect(response.body).to include("Write the November 2026 report", "once its report is approved",
                                        "The next one, for December 2026, is requested on December 31")
    end
  end

  it "reminds the person once when a requested report still isn't sent a few days on" do
    turn_on!
    s = travel_to(Date.new(2026, 12, 1)) { set_up!(frequency: "monthly", report: "note", approval: "required") }
    payment = s.payments.pay.order(:pay_on).first
    reminders = -> { Notification.where(kind: "stipend_report_reminder", user_id: andie.user.id).count }

    travel_to(Time.zone.local(2026, 12, 31, 7)) { StipendsDailyJob.run_for(org, on: Date.current) }
    expect(payment.reload.report_requested_at).to be_present
    travel_to(Time.zone.local(2027, 1, 2, 7)) { StipendsDailyJob.run_for(org, on: Date.current) }
    expect(reminders.call).to eq(0)
    travel_to(Time.zone.local(2027, 1, 3, 7)) { StipendsDailyJob.run_for(org, on: Date.current) }
    travel_to(Time.zone.local(2027, 1, 4, 7)) { StipendsDailyJob.run_for(org, on: Date.current) }
    expect(reminders.call).to eq(1)
    expect(payment.reload.report_reminded_at).to be_present
  end

  it "keeps stipends on while one is running" do
    turn_on!
    travel_to(Date.new(2026, 12, 1)) do
      set_up!
      patch manage_staffing_settings_path, params: { updating_stipends: "1", stipends_enabled: "0" }
      expect(org.reload.stipends_enabled?).to be(true)
    end
  end

  it "lets a bookkeeper see stipends but not change them" do
    turn_on!
    s = travel_to(Date.new(2026, 12, 1)) { set_up! }
    viewer = create(:user, password: password)
    create(:organization_role, user: viewer, organization: org, company_role: "viewer").apply_access!(roles: [ "bookkeeper" ])
    sign_in(viewer)
    post set_organization_path(id: org.id)
    get manage_staffing_stipend_path(s)
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("End the stipend")
    post manage_end_staffing_stipend_path(s), params: { ends_on: "2026-12-31" }
    expect(s.reload.ends_on).to be_nil
  end
end
