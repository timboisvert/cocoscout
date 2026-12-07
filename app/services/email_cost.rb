# frozen_string_literal: true

# What emails to followers cost the organization that sent them, in cents:
# the ones a pack paid for, at the price of the pack each came out of
# (packs are used oldest first). Included emails cost nothing. For the small
# lines beside a send and a sent email (Tim, 2026-12-06: so producers
# "understand in that moment in small ways why it's a good value").
class EmailCost
  # `count` paid emails, starting after the first `offset` the organization
  # ever used. Past its last pack, at what a pack costs it today.
  def self.cents_between(organization, offset, count)
    return 0 unless count.to_i.positive?

    cents = 0.0
    position = 0
    start = offset
    remaining = count
    organization.follower_email_blocks.kept.order(:id).pluck(:emails, :price_cents).each do |emails, price|
      pack_end = position + emails
      if start < pack_end
        take = [ pack_end - start, remaining ].min
        cents += take * price.to_f / emails
        start += take
        remaining -= take
      end
      position = pack_end
      break if remaining.zero?
    end
    cents += remaining * FollowerEmailBlock.price_cents_for(organization).to_f / FollowerEmailBlock::EMAILS if remaining.positive?
    cents.round
  end

  # The next `paid_count` paid emails it sends.
  def self.cents_for(organization, paid_count)
    cents_between(organization, organization.follower_emails.sum(:paid_emails_used), paid_count)
  end

  # A sent email: its paid part, after every paid email sent before it.
  def self.for_email(follower_email)
    paid = follower_email.paid_emails_used.to_i
    return 0 if paid.zero? || follower_email.sent_at.nil?

    before = follower_email.organization.follower_emails
                           .where("sent_at < :at OR (sent_at = :at AND id < :id)", at: follower_email.sent_at, id: follower_email.id)
                           .sum(:paid_emails_used)
    cents_between(follower_email.organization, before, paid)
  end

  # Several sent emails at once, for a list of them: { id => cents }.
  def self.for_emails(organization, follower_emails)
    return {} if follower_emails.empty?

    running = 0
    order = organization.follower_emails.where.not(sent_at: nil).order(:sent_at, :id).pluck(:id, :paid_emails_used)
    offsets = order.each_with_object({}) { |(id, paid), map| map[id] = running; running += paid.to_i }
    follower_emails.to_h { |email| [ email.id, cents_between(organization, offsets[email.id].to_i, email.paid_emails_used.to_i) ] }
  end
end
