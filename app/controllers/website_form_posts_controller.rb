# frozen_string_literal: true

# POST /f/:code: where a form on an organization's own website sends
# its answers (WebsiteForm). Any fields at all are taken and kept as sent;
# the form's addresses get them by email (WebsiteFormSubmissionJob). Then the
# browser goes to the form's _next address, or to a thank-you page here.
#
# A form can also post with fetch and Accept: application/json; it gets
# {"ok": true} back, and any site may read that answer.
class WebsiteFormPostsController < ApplicationController
  allow_unauthenticated_access
  # Posted by other sites' forms, which have no CocoScout session or token.
  skip_forgery_protection
  layout "storefront"

  before_action :set_form

  # A fetch that posts JSON asks first (CORS preflight).
  def preflight
    response.headers["Access-Control-Allow-Origin"] = "*"
    response.headers["Access-Control-Allow-Methods"] = "POST"
    response.headers["Access-Control-Allow-Headers"] = "Content-Type, Accept"
    response.headers["Access-Control-Max-Age"] = "86400"
    head :no_content
  end

  def create
    body = request.request_parameters
    return finish(body) if WebsiteFormSubmission.bot?(body)
    return refuse(:forbidden) unless @form.accepts_from?(request.origin.presence || request.referer)
    return refuse(:too_many_requests) if @form.over_daily_limit?

    fields = WebsiteFormSubmission.fields_from(body)
    return refuse(:unprocessable_entity) if fields.empty?

    submission = @form.submissions.create!(
      organization: @form.organization,
      fields: fields,
      email: WebsiteFormSubmission.reply_address(body, fields),
      subject: body["_subject"].to_s.squish.first(200).presence,
      page_url: request.referer.to_s.first(2000).presence,
      ip_address: request.remote_ip,
      user_agent: request.user_agent.to_s.first(500).presence
    )
    @form.update_column(:last_submitted_at, submission.created_at)
    WebsiteFormSubmissionJob.perform_later(submission.id)
    finish(body)
  end

  private

  def set_form
    @form = WebsiteForm.includes(:organization).find_by(short_code: params[:code].to_s.upcase)
    return head(:not_found) unless @form

    @organization = @form.organization
    @storefront_organization = @organization
    @storefront_sold_line = ""
    @storefront_brand = "Sent with CocoScout"
    @storefront_home = nil
  end

  # A bot's post ends here too, looking like it worked, so it learns nothing.
  def finish(body)
    response.headers["Access-Control-Allow-Origin"] = "*"
    return render(json: { ok: true }) if request.format.json?

    next_url = body["_next"].to_s.strip
    return redirect_to(next_url, allow_other_host: true, status: :see_other) if next_url.match?(%r{\Ahttps?://[^\s/]+}i)

    @back_url = request.referer if request.referer.to_s.match?(%r{\Ahttps?://}i)
    render :thanks
  end

  def refuse(status)
    response.headers["Access-Control-Allow-Origin"] = "*"
    request.format.json? ? render(json: { ok: false }, status: status) : head(status)
  end
end
