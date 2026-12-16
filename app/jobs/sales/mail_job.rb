# frozen_string_literal: true

module Sales
  # Every few minutes for each rep with a connected inbox: replies are read
  # first, so a reply that just came in stops the email that was next.
  class MailJob < ApplicationJob
    queue_as :background
    limits_concurrency to: 1, key: "sales-mail", duration: 10.minutes

    def perform
      SalesRep.current.where(inbox_status: "connected").find_each do |rep|
        Reader.new(rep).read!
        Sender.new(rep.reload).send_next!
      rescue Sender::NotReady, GmailApi::Error => e
        Rails.logger.warn("[Sales::MailJob] #{rep.name}: #{e.message}")
      end
    end
  end
end
