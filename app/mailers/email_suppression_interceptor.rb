# frozen_string_literal: true

# Ordinary mail doesn't go to an address that bounced for good or marked an
# email as spam (EmailSuppression), as newsletters and sales mail already
# don't: each one sent there costs CocoScout's sending reputation. What the
# person asked for or paid for still goes (ALWAYS_SENT): a sign-in code,
# tickets, a registration, an invoice, a receipt, a tax form. Whoever it was
# for still gets the notification in CocoScout.
#
# Registered before EmailLogInterceptor, which reads NOT_SENT and logs the
# email as not sent, with the reason (Tim, 2026-12-31).
class EmailSuppressionInterceptor
  NOT_SENT = "X-CocoScout-Not-Sent"
  ALWAYS_SENT = %w[
    AuthMailer TicketOrderMailer TicketDonationMailer TicketGiftCertificateMailer TicketMembershipMailer
    TicketSubscriptionMailer TicketGroupMailer CourseRegistrationMailer InvoiceMailer DonationLetterMailer
    StaffTaxFormMailer
  ].freeze
  REASONS = {
    "bounced" => "Not sent: an earlier email to this address bounced.",
    "complained" => "Not sent: this address marked an earlier email as spam."
  }.freeze

  def self.delivering_email(message)
    # Emails to followers and The Scouting Report check the list themselves.
    return if EmailLogInterceptor.header_value(message, "X-CocoScout-Stream").present?
    return if ALWAYS_SENT.include?(EmailLogInterceptor.header_value(message, "X-Mailer-Class"))

    to = Array(message.to).map { |address| address.to_s.strip.downcase }
    return if to.empty?

    stopped = EmailSuppression.where(email: to).pluck(:email, :reason).to_h
    return if stopped.empty?

    left = Array(message.to).reject { |address| stopped.key?(address.to_s.strip.downcase) }
    if left.empty?
      message.perform_deliveries = false
      message.header[NOT_SENT] = stopped.values.first
    else
      message.to = left
    end
  rescue StandardError => e
    # Never in the way of an email.
    Rails.logger.error("[EmailSuppressionInterceptor] #{e.class}: #{e.message}")
  end
end
