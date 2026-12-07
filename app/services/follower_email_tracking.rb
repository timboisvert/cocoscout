# frozen_string_literal: true

# Opens and clicks for each copy of a newsletter (newsletters plan, step 7),
# counted by CocoScout itself: every link in a copy goes through
# /e/c/<copy>/<link>, which notes the click and sends the reader on, and a
# one-pixel picture at /e/o/<copy> notes an open.
#
# A click is only ever sent on to a link the email itself carries
# (FollowerEmailLink), never to an address in the request. Opens are
# approximate, and every page that shows them says so: Apple Mail fetches
# an email's pictures whether or not anyone reads it, and other mail apps
# never fetch them at all.
module FollowerEmailTracking
  LINK = /<a\b[^>]*?\bhref="([^"]+)"/i
  # Never sent through a counter: leaving a list has to work whatever
  # happens here.
  UNTRACKED = %r{/followers/unsubscribe/|/scouting-report/stop/|\A(mailto:|tel:|#)}

  module_function

  # The copy's HTML with its links counted and the open picture added.
  def apply(html, delivery, url_options:)
    email = delivery.follower_email
    known = email.follower_email_links.to_a.index_by(&:url)
    token = token_for(delivery.id)
    routes = Rails.application.routes.url_helpers
    tracked = html.gsub(LINK) do |tag|
      url = CGI.unescapeHTML(Regexp.last_match(1))
      next tag if url.match?(UNTRACKED) || !url.match?(%r{\Ahttps?://}i)

      link = known[url] ||= link_for(email, url, known.size)
      next tag unless link

      tag.sub(%(href="#{Regexp.last_match(1)}"), %(href="#{routes.email_click_url(token: token, link: link.id, **url_options)}"))
    end
    pixel = %(<img src="#{routes.email_open_url(token: token, **url_options)}" width="1" height="1" alt="" style="display:block;width:1px;height:1px;border:0" />)
    tracked.include?("</body>") ? tracked.sub("</body>", "#{pixel}</body>") : tracked + pixel
  end

  def link_for(email, url, position)
    email.follower_email_links.create!(url: url, position: position)
  rescue ActiveRecord::RecordNotUnique
    email.follower_email_links.reload.find_by(url: url) || email.follower_email_links.create(url: url, position: email.follower_email_links.maximum(:position).to_i + 1)
  rescue ActiveRecord::RecordInvalid
    nil
  end

  # A short address for a copy that can't be guessed from its number.
  def token_for(delivery_id)
    "#{delivery_id}-#{OpenSSL::HMAC.hexdigest('SHA256', key, delivery_id.to_s).first(16)}"
  end

  def delivery_for(token)
    id, digest = token.to_s.split("-", 2)
    return nil unless id.to_s.match?(/\A\d+\z/) && digest.present?
    return nil unless ActiveSupport::SecurityUtils.secure_compare(token_for(id), token.to_s)

    FollowerEmailDelivery.find_by(id: id)
  end

  def key = Rails.application.key_generator.generate_key("follower-email-tracking", 32)

  def opened!(delivery, at: Time.current)
    return unless delivery

    FollowerEmailDelivery.where(id: delivery.id).update_all([ "opened_at = COALESCE(opened_at, ?), opens_count = opens_count + 1", at ])
  end

  # A click is an open too: mail apps that never fetch pictures still click.
  def clicked!(delivery, link, at: Time.current)
    return unless delivery && link && link.follower_email_id == delivery.follower_email_id

    FollowerEmailDelivery.where(id: delivery.id).update_all(
      [ "clicked_at = COALESCE(clicked_at, ?), clicks_count = clicks_count + 1, opened_at = COALESCE(opened_at, ?)", at, at ]
    )
    FollowerEmailLink.where(id: link.id).update_all("clicks_count = clicks_count + 1")
    FollowerEmailClick.create!(follower_email_delivery_id: delivery.id, follower_email_link_id: link.id, created_at: at)
  end
end
