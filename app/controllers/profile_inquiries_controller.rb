# frozen_string_literal: true

# POST /<address>/contact: the form the Contact button on a performer's public
# profile opens (Tim, 2026-12-15). Anyone can use it, signed in or not. The
# answer takes the form's place in its window: what to correct, or that the
# message was sent.
class ProfileInquiriesController < ApplicationController
  allow_unauthenticated_access
  before_action :resume_session
  before_action :set_person

  # Every try counts, one with a mistake in it too, so it is generous; what is
  # sent has its own limits (ProfileInquiry, and a day's in rack_attack.rb).
  rate_limit to: 15, within: 10.minutes, only: :create, name: "profile_inquiry", with: lambda {
    @inquiry = built
    @problem = "That was a lot of tries in a few minutes. Wait a little while, then press Send again."
    answer(:too_many_requests)
  }

  def create
    @inquiry = built
    return answer(:unprocessable_content) unless @inquiry.valid?
    return sent if bot? || @inquiry.repeat?

    if @inquiry.over_limit?
      @problem = "This can't be sent today. Try again tomorrow."
      return answer(:too_many_requests)
    end

    @inquiry.save!
    ProfileInquiryDelivery.new(@inquiry).deliver!
    sent
  end

  private

  # Only a profile that is open and shows the button can be written to.
  def set_person
    @person = Person.find_by(public_key: params[:public_key])
    head :not_found unless @person && PublicProfile.new(@person).contact?
  end

  def built
    given = params.fetch(:profile_inquiry, {}).permit(:name, :email, :body)
    ProfileInquiry.new(given.merge(person: @person))
  end

  # A field no one sees, filled in: a script's post. It is answered as if it worked, so it learns nothing.
  def bot?
    return false if params[:website].blank?

    Rails.logger.warn("[ProfileInquiries] honeypot tripped ip=#{request.remote_ip}")
    true
  end

  def sent
    @sent = true
    answer(:ok)
  end

  def answer(status)
    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: turbo_stream.replace("profile-contact", partial: "public_profiles/person/contact_form",
                                                                     locals: { person: @person, inquiry: @inquiry, sent: @sent, problem: @problem }), status: status
      end
      format.html { redirect_to public_profile_path(@person.public_key), status: :see_other }
    end
  end
end
