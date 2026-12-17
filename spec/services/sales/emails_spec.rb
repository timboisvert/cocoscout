# frozen_string_literal: true

require "rails_helper"

# Sales emails, out and back (Tim, 2026-12-16): a person approves each first
# email, follow-ups go by themselves, and a reply stops them.
RSpec.describe "Sales emails" do
  include ActiveJob::TestHelper

  let(:rep) { create(:sales_rep) }
  let!(:gmail) { sales_ready(rep) }
  let(:program) { SalesProgram.find_by!(key: "comedy") }
  let(:lead) { create(:lead, stage: "chosen", sales_program: program, sales_rep: rep) }
  let(:sender) { Sales::Sender.new(rep) }
  let(:sentence) { "Your open mic has run every week since 2019." }

  # Tuesday, January 5, 2027, 11:00 AM in New York.
  before { travel_to Time.zone.local(2027, 1, 5, 10, 0) }
  after { travel_back }

  def approve(one = lead) = Sales::Sender.approve!(one, rep, sentence: sentence, by: nil)
  def start_program
    approve
    sender.send_next!
  end
  def program_emails = lead.sales_emails.program.order(:step)

  it "sends a first email a person approved, with the law's footer and one-click unsubscribe" do
    start_program
    mail = gmail.sent.sole[:mail]
    text = mail.text_part.decoded
    expect(mail.to).to eq([ "hello@lanternroom.example" ])
    expect(mail.from).to eq([ "andie@sales.example" ])
    expect(mail[:from].display_names).to eq([ "Andie at CocoScout" ])
    expect(program_emails.first.from_name).to eq("Andie at CocoScout")
    expect(mail.subject).to eq("Ticketing and comic pay at The Lantern Room")
    expect(text).to include(sentence, "first three months of CocoScout Pro are free", "April 30", "Andie Wonnacott", "1 Example Street")
    expect(text).not_to match(/\{\{|\[|Mailgun|Stripe/)
    expect(mail.header["List-Unsubscribe"].to_s).to include("https://sales.example/u/")
    expect(mail.header["List-Unsubscribe-Post"].to_s).to eq("List-Unsubscribe=One-Click")
    expect(lead.reload).to have_attributes(stage: "emailing", offer: include("months" => 3))
    expect(program_emails.pluck(:status)).to eq(%w[sent waiting waiting waiting])
    expect(program_emails.pluck(:due_on)).to eq([ Date.new(2027, 1, 5), Date.new(2027, 1, 11), Date.new(2027, 1, 19), Date.new(2027, 2, 1) ])
  end

  it "won't approve without a sentence, or one for an address that asked us to stop" do
    expect { Sales::Sender.approve!(lead, rep, sentence: " ", by: nil) }.to raise_error(Sales::Sender::NotReady, /sentence/)
    SalesStop.stop!("hello@lanternroom.example", reason: "asked")
    expect { approve }.to raise_error(Sales::Sender::NotReady, /asked not to be emailed/)
    expect(gmail.sent).to be_empty
  end

  it "sends nothing with no domain, address, or inbox, while paused, at night, or on a weekend" do
    approve
    allow(Sales::Settings).to receive(:host).and_return(nil)
    sender.send_next!
    allow(Sales::Settings).to receive(:host).and_return("sales.example")
    Sales::Settings.mailing_address = ""
    sender.send_next!
    Sales::Settings.mailing_address = "1 Example Street"
    Sales::Settings.pause!("Looking into it.")
    sender.send_next!
    Sales::Settings.resume!
    rep.update!(inbox_status: "none")
    sender.send_next!
    rep.update!(inbox_status: "connected")
    [ Time.zone.local(2027, 1, 5, 8, 0), Time.zone.local(2027, 1, 5, 14, 30), Time.zone.local(2027, 1, 9, 11, 0), Time.zone.local(2027, 1, 18, 11, 0) ].each { |now| sender.send_next!(now: now) }
    expect(gmail.sent).to be_empty
    sender.send_next!
    expect(gmail.sent.size).to eq(1)
  end

  it "follows up in the same thread, on its day, with the text as it is then" do
    start_program
    Sales::Texts.change!(Sales::Texts.for_step(program, 2), body: "Hello again, {{organization}}.")
    travel_to Time.zone.local(2027, 1, 8, 10, 0)
    sender.send_next!
    expect(gmail.sent.size).to eq(1)
    travel_to Time.zone.local(2027, 1, 11, 10, 0)
    sender.send_next!
    sent = gmail.sent.last
    expect(sent[:thread]).to eq("thread1")
    expect(sent[:mail].subject).to eq("Re: Ticketing and comic pay at The Lantern Room")
    expect(sent[:mail].text_part.decoded).to start_with("Hello again, The Lantern Room.")
    expect(sent[:mail].in_reply_to).to eq(gmail.sent.first[:mail].message_id)
  end

  it "keeps the words a person approved when the text changes before it goes" do
    approve
    Sales::Texts.change!(Sales::Texts.for_step(program, 1), subject: "New subject", body: "New words. {{sentence}}")
    sender.send_next!
    expect(gmail.sent.sole[:mail].subject).to eq("Ticketing and comic pay at The Lantern Room")
  end

  it "stops at a reply, puts it on the lead, and notifies the rep" do
    rep.update!(user: create(:user))
    start_program
    gmail.comes_in(from: "Priya Nair <priya@lanternroom.example>", thread: "thread1", body: "Can it do two shows?\n\nOn Tue, Jan 5, 2027 at 11:00 AM Andie wrote:\n> Hello,")
    gmail.comes_in(from: "a-friend@elsewhere.example", body: "Dinner?")
    Sales::Reader.new(rep).read!
    reply = lead.sales_emails.to_answer.sole
    expect(reply.body).to eq("Can it do two shows?")
    expect(SalesEmail.count).to eq(5)
    expect(lead.reload.stage).to eq("talking")
    expect(lead.lead_contacts.pluck(:email)).to include("priya@lanternroom.example")
    expect(program_emails.pluck(:status)).to eq(%w[sent stopped stopped stopped])
    expect(Notification.where(user: rep.user, kind: "sales_reply").count).to eq(1)
    Sales::Reader.new(rep).read!
    expect(lead.sales_emails.to_answer.count).to eq(1)
  end

  it "never writes again to someone who replies stop, on any later lead" do
    start_program
    gmail.comes_in(from: "hello@lanternroom.example", thread: "thread1", body: "Please remove me from your list.")
    Sales::Reader.new(rep).read!
    expect(lead.reload.stage).to eq("unsubscribed")
    expect(SalesStop.stopped?("HELLO@lanternroom.example")).to be(true)
    expect { approve(create(:lead, name: "Again", stage: "chosen", sales_program: program, sales_rep: rep)) }.to raise_error(Sales::Sender::NotReady)
  end

  it "waits out an automatic answer, until the day it gives" do
    start_program
    gmail.comes_in(from: "hello@lanternroom.example", thread: "thread1", subject: "Out of office", body: "Back on January 25.", headers: { "Auto-Submitted" => "auto-replied" })
    Sales::Reader.new(rep).read!
    expect(lead.reload).to have_attributes(stage: "emailing", emails_wait_until: Date.new(2027, 1, 25))
    travel_to Time.zone.local(2027, 1, 12, 10, 0)
    sender.send_next!
    expect(gmail.sent.size).to eq(1)
  end

  it "stops at a bounce, and pauses everything after more than three in the last hundred" do
    start_program
    gmail.comes_in(from: "mailer-daemon@googlemail.com", thread: "thread1", subject: "Delivery Status Notification (Failure)", body: "550 5.1.1 no such user")
    Sales::Reader.new(rep).read!
    expect(SalesStop.find_by(email: "hello@lanternroom.example").reason).to eq("bounced")
    expect(program_emails.pluck(:status)).to eq(%w[sent stopped stopped stopped])
    expect(Sales::Settings).not_to be_paused
    3.times do |i|
      other = create(:lead, name: "Lead #{i}", email: "a#{i}@example.com")
      other.sales_emails.create!(kind: "program", step: 1, status: "sent", sent_at: Time.current)
      other.sales_emails.create!(kind: "bounce", status: "came_in", sent_at: Time.current)
    end
    Sales::Sender.check_bounces!
    expect(Sales::Settings).to be_paused
  end

  it "never sends twice when Google doesn't answer" do
    approve
    gmail.failure = Net::ReadTimeout.new
    expect { sender.send_next! }.to raise_error(Sales::Sender::NotReady)
    expect(program_emails.sole.status).to eq("failed")
    gmail.failure = nil
    sender.send_next!
    expect(gmail.sent).to be_empty
  end

  it "keeps to the day's limit, spread out" do
    12.times { |i| approve(create(:lead, name: "Lead #{i}", email: "a#{i}@example.com", stage: "chosen", sales_program: program, sales_rep: rep)) }
    100.times do |i|
      travel_to Time.zone.local(2027, 1, 5, 9, 0) + (i * 3).minutes
      sender.send_next!
    end
    expect(gmail.sent.size).to eq(10)
    travel_to Time.zone.local(2027, 1, 5, 9, 1)
    expect(Sales::Day.new(rep).full_because).to start_with("Today's limit of 10")
  end

  describe "a week" do
    def went_out(count, on:, kind: "program", **more)
      count.times do |i|
        one = create(:lead, name: "#{on} #{i}", email: "#{on}-#{i}@example.com")
        one.sales_emails.create!(kind: kind, step: (1 if kind == "program"), status: "sent", sales_rep: rep, sent_at: on.in_time_zone + 11.hours, **more)
      end
    end

    it "is its working days' most, and steps up only after a week that sent at least half" do
      went_out(19, on: Date.new(2027, 1, 5))
      expect(Sales::Day.new(rep, Date.new(2027, 1, 12)).most).to eq(10)
      went_out(1, on: Date.new(2027, 1, 6))
      expect(Sales::Day.new(rep, Date.new(2027, 1, 12))).to have_attributes(most: 15, week_most: 75)
      # Nothing in the second week: the third is the same, short of Martin Luther King Jr. Day.
      expect(Sales::Day.new(rep, Date.new(2027, 1, 19))).to have_attributes(most: 15, week_most: 60)
      expect(Sales::Day.new(rep, Date.new(2027, 4, 5)).most).to eq(10)
    end

    it "stops everything new at its limit, and never an answer" do
      start_program
      gmail.comes_in(from: "hello@lanternroom.example", thread: "thread1", body: "What does it cost?")
      Sales::Reader.new(rep).read!
      rep.update!(hand_sent: { "2027-01-04" => 49 })
      day = Sales::Day.new(rep)
      expect(day).to have_attributes(left: 0, week_left: 0, sent_this_week: 50)
      expect(day.full_because).to eq("This week's limit of 50 emails has been reached. More can go out on Monday, January 11.")
      other = create(:lead, name: "Other", email: "other@example.com", stage: "chosen", sales_program: program, sales_rep: rep)
      approve(other)
      travel 1.hour
      sender.send_next!
      expect { sender.answer!(other, body: "Hello", subject: "Hello", to: "other@example.com") }.to raise_error(Sales::Sender::NotReady, /This week's limit of 50/)
      expect(gmail.sent.size).to eq(1)
      sender.answer!(lead, body: "It is $29 per month.", to: "hello@lanternroom.example")
      expect(gmail.sent.size).to eq(2)
    end

    it "counts new emails the rep wrote in the inbox, once each, and not their answers" do
      start_program
      gmail.comes_in(from: "friend@example.com", thread: "somebody-wrote", body: "Hello")
      gmail.by_hand.push({ "id" => "a", "threadId" => "draft-a" }, { "id" => "b", "threadId" => "draft-b" },
                         { "id" => "c", "threadId" => "somebody-wrote" }, { "id" => "d", "threadId" => "draft-a" })
      2.times { Sales::Reader.new(rep.reload).read! }
      expect(rep.reload.hand_sent["2027-01-05"]).to eq(2)
      expect(Sales::Day.new(rep)).to have_attributes(sent_today: 3, left: 7)
    end

    it "counts the week's days again on the first look of a day" do
      rep.update!(inbox_checked_at: 1.day.ago, hand_sent: {})
      Sales::Reader.new(rep).read!
      expect(rep.reload.hand_sent.keys).to eq(%w[2027-01-03 2027-01-04 2027-01-05])
    end
  end

  it "holds an email whose text names an offer that has ended" do
    start_program
    lead.reload.update!(offer: nil)
    travel_to Time.zone.local(2027, 1, 11, 10, 0)
    sender.send_next!
    Sales::Offer.save!(months: 3, nonprofit_months: 6, ends_on: Date.new(2027, 4, 30), on: false)
    travel_to Time.zone.local(2027, 1, 19, 10, 0)
    sender.send_next!
    expect(program_emails.find_by(step: 3)).to have_attributes(status: "held", held_because: "The offer has ended, and this text names it.")
  end

  it "answers in the same thread, and not while anything is left in brackets" do
    start_program
    gmail.comes_in(from: "hello@lanternroom.example", thread: "thread1", body: "What does it cost?")
    Sales::Reader.new(rep).read!
    expect { sender.answer!(lead, body: "I will call in [month].", to: "hello@lanternroom.example") }.to raise_error(Sales::Sender::NotReady, /brackets/)
    sender.answer!(lead, body: "It is $29 per month.", to: "hello@lanternroom.example")
    expect(gmail.sent.last).to include(thread: "thread1")
    expect(lead.sales_emails.to_answer).to be_empty
  end

  describe "the texts" do
    it "are twenty-three, and a deploy never writes over one" do
      expect(Sales::Texts.all.count).to eq(23)
      text = Sales::Texts.for_step(program, 1)
      Sales::Texts.change!(text, subject: "Hi {{organization}}", body: "{{sentence}} Hi.")
      Sales::Texts.ensure!
      expect(text.reload.subject).to eq("Hi {{organization}}")
      expect(Sales::Texts.versions(text).sole.subject).to eq("Ticketing and comic pay at {{organization}}")
    end

    it "can't lose what the law requires, or name a fill-in that isn't one" do
      expect { Sales::Texts.change!(Sales::Texts.footer, body: "From {{mailing_address}}") }.to raise_error(Sales::Texts::Invalid, /unsubscribe link/)
      expect { Sales::Texts.change!(Sales::Texts.for_step(program, 2), body: "Hi {{orgnization}}") }.to raise_error(Sales::Texts::Invalid, /orgnization/)
      expect { Sales::Texts.change!(Sales::Texts.for_step(program, 1), subject: "Hi", body: "Hi") }.to raise_error(Sales::Texts::Invalid, /sentence/)
    end

    it "fill in completely, for everyone and for nonprofits" do
      SalesProgram.find_each do |one|
        sample = Sales::Composer.sample(rep, program: one)
        (1..4).each { |step| expect(sample.program_email(step)).to have_attributes(problems: [], body: satisfy { |body| !body.match?(/\{\{|\}\}|  /) }) }
      end
      expect(Sales::Composer.sample(rep, program: SalesProgram.find_by(key: "community")).program_email(1).body).to include("first six months")
    end
  end

  it "never connects an address at cocoscout.com or a free inbox" do
    expect(Sales::Settings.address_problem("andie@cocoscout.com")).to be_present
    expect(Sales::Settings.address_problem("andie@mail.cocoscout.com")).to be_present
    expect(Sales::Settings.address_problem("andie@gmail.com")).to be_present
    expect(Sales::Settings.address_problem("andie@sales.example")).to be_nil
  end
end
