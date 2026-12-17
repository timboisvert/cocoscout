# frozen_string_literal: true

# An inbox at Google that isn't one: what would have gone out, and the mail
# that came in.
class FakeGmail
  attr_reader :sent, :inbox
  attr_accessor :failure

  def initialize
    @sent = []
    @inbox = {}
  end

  def send_message(raw, thread_id: nil)
    raise failure if failure

    @sent << { mail: Mail.read_from_string(raw), thread: thread_id }
    { "id" => "#{thread_id ? "out" : "thread"}#{@sent.size}", "threadId" => thread_id || "thread#{@sent.size}" }
  end

  def comes_in(from:, body:, thread: "other", subject: "Re: Ticketing", headers: {})
    id = "in#{@inbox.size + 1}"
    mail = Mail.new(from: from, to: "andie@sales.example", subject: subject, body: body, charset: "UTF-8")
    headers.each { |name, value| mail.header[name] = value }
    @inbox[id] = { "id" => id, "threadId" => thread, "mail" => mail, "internalDate" => (Time.current.to_f * 1000).to_i.to_s }
  end

  # What the rep wrote in the inbox themself today, oldest first:
  # [{ "id", "threadId" }]. As at Google, the two are never the same.
  def by_hand = @by_hand ||= []
  def first_in_thread(thread) = (@inbox.values + by_hand).find { |message| message["threadId"] == thread }&.fetch("id") || thread

  def list(query, most: 200)
    return (query.include?("after:#{Date.current.beginning_of_day.to_i} ") ? by_hand + @sent.each_index.map { |i| { "id" => "thread#{i + 1}", "threadId" => "thread#{i + 1}" } } : []) if query.start_with?("in:sent")

    @inbox.values.reverse.map { |message| message.slice("id", "threadId") }.first(most)
  end
  def headers_of(id) = { "payload" => { "headers" => [ { "name" => "From", "value" => @inbox[id]["mail"][:from].to_s } ] } }
  def message(id) = @inbox.fetch(id)
end

module SalesHelpers
  def sales_ready(rep)
    Sales::Texts.ensure!
    SuperadminTemplates.ensure!(keys: %w[superadmin_sales_reply superadmin_sales_prime superadmin_sales_week])
    allow(Sales::Settings).to receive(:host).and_return("sales.example")
    Sales::Settings.mailing_address = "1 Example Street, Millbrook, NC 28001"
    rep.update!(inbox_email: "andie@sales.example", inbox_status: "connected")
    FakeGmail.new.tap { |gmail| allow(Sales::GmailApi).to receive(:for).and_return(gmail) }
  end
end

RSpec.configure { |config| config.include SalesHelpers }
