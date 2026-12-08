# frozen_string_literal: true

# Where a newsletter's links and its one-pixel picture point
# (FollowerEmailTracking). No sign-in, no session, nothing kept about the
# browser: only that this copy was opened, or this link in it clicked.
class EmailTrackingController < ActionController::Base
  PIXEL = Base64.decode64("R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7").freeze

  skip_forgery_protection

  def open
    FollowerEmailTracking.opened!(FollowerEmailTracking.delivery_for(params[:token]))
    response.headers["Cache-Control"] = "no-store, private"
    send_data PIXEL, type: "image/gif", disposition: "inline"
  end

  # Sent on only to a link this copy's email carries.
  def click
    delivery = FollowerEmailTracking.delivery_for(params[:token])
    link = delivery && FollowerEmailLink.find_by(id: params[:link], follower_email_id: delivery.follower_email_id)
    return redirect_to(root_url, allow_other_host: false) unless link

    FollowerEmailTracking.clicked!(delivery, link)
    redirect_to link.url, allow_other_host: true
  end
end
