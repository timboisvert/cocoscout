# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/dev/scheduled_mail").to_s

# In development, nothing the schedule sends opens in the browser (Tim,
# 2026-12-16). The mark has to reach the email's own delivery job, which the
# scheduled job queues two or three jobs later.
RSpec.describe Dev::ScheduledMail do
  let(:job_class) do
    stub_const("MarkedSpecJob", Class.new(ActiveJob::Base) do
      prepend Dev::ScheduledMail::Job
      cattr_accessor :seen, default: []
      def perform(deeper)
        seen << Dev::ScheduledMail.on?
        self.class.queued = self.class.new(deeper - 1).serialize if deeper.positive?
      end
      cattr_accessor :queued
    end)
  end

  let(:task) do
    klass = job_class
    Class.new do
      define_method(:enqueue) { |at:| klass.new(2).serialize }
      prepend Dev::ScheduledMail::Task
    end.new
  end

  def run(data)
    job_class.queued = nil
    ActiveJob::Base.deserialize(data).perform_now
    job_class.queued
  end

  it "marks a scheduled task's job and every job it queues in turn" do
    data = task.enqueue(at: Time.current)
    data = run(data) while data
    expect(job_class.seen).to eq([ true, true, true ])
    expect(described_class).not_to be_on
  end

  it "keeps the mark when a scheduled job is queued again, as a retry is" do
    job = ActiveJob::Base.deserialize(task.enqueue(at: Time.current))
    expect(job.serialize).to include(described_class::MARK => true)
  end

  it "leaves a job a person's action queues alone, after a scheduled one too" do
    run(task.enqueue(at: Time.current))
    run(job_class.new(0).serialize)
    expect(job_class.seen).to eq([ true, false ])
  end
end
