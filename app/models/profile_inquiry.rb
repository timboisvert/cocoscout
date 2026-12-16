# frozen_string_literal: true

# What someone wrote to a performer with the Contact button on their public
# profile (Tim, 2026-12-15). It reaches the performer as a notification and
# an email (ProfileInquiryDelivery); the visitor needs no account and never
# sees the performer's email address or phone number. Kept so a performer
# can't be flooded and the same words sent twice arrive once.
class ProfileInquiry < ApplicationRecord
  # The most one performer is sent in a day, from everyone together.
  DAILY_LIMIT = 30
  # The most one email address may send in a day, to everyone together.
  SENDER_DAILY_LIMIT = 10
  REPEAT = 1.hour
  # A name is a name, not somewhere to put a link: it stands in the subject
  # line and in the notification.
  WEB_ADDRESS = %r{://|\bwww\.|\b[a-z0-9-]+\.(?:com|net|org|io|co|ru|xyz|top|info|biz|site|online|link|shop)\b}i

  belongs_to :person

  normalizes :name, with: ->(value) { value.to_s.squish }
  normalizes :email, with: ->(value) { value.to_s.strip.downcase }
  normalizes :body, with: ->(value) { value.to_s.gsub(/\r\n?/, "\n").gsub(/\n{3,}/, "\n\n").strip }

  validates :name, presence: { message: "Enter your name." }, length: { maximum: 80, message: "Enter a shorter name." }
  validates :name, format: { without: WEB_ADDRESS, message: "Enter your name without a web address." }
  validates :email, presence: { message: "Enter your email address." }
  validates :email, format: { with: URI::MailTo::EMAIL_REGEXP, message: "Enter a whole email address, such as name@example.com." },
                    length: { maximum: 100, message: "Enter a shorter email address." }, if: -> { email.present? }
  validates :body, presence: { message: "Enter a message." }, length: { maximum: 4000, message: "Enter a shorter message, up to 4,000 characters." }

  scope :today, -> { where(created_at: 1.day.ago..) }

  # The same words from the same address, a moment ago: a second press, or the page sent again.
  def repeat?
    ProfileInquiry.exists?(person_id: person_id, email: email, body: body, created_at: REPEAT.ago..)
  end

  def over_limit?
    ProfileInquiry.today.where(person_id: person_id).count >= DAILY_LIMIT ||
      ProfileInquiry.today.where(email: email).count >= SENDER_DAILY_LIMIT
  end
end
