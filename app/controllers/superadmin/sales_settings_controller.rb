# frozen_string_literal: true

module Superadmin
  # Sales, Settings: the reps and their inboxes, the mailing address, and
  # the addresses we never write to. An inbox is connected once, by its rep,
  # with Google's own sign-in (Tim, 2026-12-16: "each person who's using it
  # can connect their inbox").
  class SalesSettingsController < SalesController
    before_action :set_rep, only: %i[update_rep connect disconnect]

    def show
      @reps = SalesRep.order(Arel.sql("ended_on IS NOT NULL"), :id).includes(:user)
      @people = User.where(email_address: User::SUPERADMIN_EMAILS).where.not(id: SalesRep.where.not(user_id: nil).select(:user_id)).includes(:default_person)
      @stops = SalesStop.order(created_at: :desc).limit(200).to_a
      @stops_count = SalesStop.count
    end

    def update
      ::Sales::Settings.mailing_address = params[:mailing_address]
      back "The mailing address was saved. It goes at the foot of every sales email."
    end

    def pause
      ::Sales::Settings.pause!("#{Current.user.person&.first_name || 'A superadmin'} paused them.")
      redirect_back_or_to superadmin_sales_settings_path, notice: "Every sales email is paused.", status: :see_other
    end

    def resume
      ::Sales::Settings.resume!
      redirect_back_or_to superadmin_sales_settings_path, notice: "Sales emails go out again.", status: :see_other
    end

    def stop
      email = params[:email].to_s.strip.downcase
      return back(alert: "Enter an email address, like hello@example.com.") unless email.match?(URI::MailTo::EMAIL_REGEXP)

      SalesStop.stop!(email, reason: "by_hand")
      back "#{email} is never written to again."
    end

    def create_rep
      user = User.where(email_address: User::SUPERADMIN_EMAILS).find_by(id: params[:user_id]) if params[:user_id].present?
      rep = SalesRep.new(name: params[:name].presence || user&.person&.name.to_s, user: user)
      return back(alert: "That person is already a sales rep.") if user && SalesRep.exists?(user: user)

      rep.save ? back("#{rep.name} is a sales rep. Connect their inbox next.") : back(alert: rep.errors.map(&:message).first)
    end

    # Their rates, or their last day. A rate changes what is earned from now
    # on, never what a month already has.
    def update_rep
      if params.key?(:ended_on)
        day = day_from(params[:ended_on]) || Date.current
        @rep.leave!(day)
        return back("#{@rep.name}'s last day is #{day.strftime('%B %-d, %Y')}. Nothing sold after it earns commission.")
      end
      @rep.update(params.permit(:name, :first_year_percent, :later_percent)) ? back("#{@rep.name} was saved.") : back(alert: @rep.errors.map(&:message).first)
    end

    def connect
      return back(alert: "Google sign-in for sales isn't set up yet.") unless ::Sales::GmailApi.configured?

      state = SecureRandom.hex(16)
      session[:sales_inbox] = { "state" => state, "rep" => @rep.id }
      redirect_to ::Sales::GmailApi.authorize_url(state: state, redirect_uri: superadmin_sales_inbox_callback_url, hint: @rep.inbox_email), allow_other_host: true
    end

    def callback
      pending = session.delete(:sales_inbox) || {}
      return back(alert: "That Google sign-in did not match. Try connecting again.") if params[:state].blank? || params[:state] != pending["state"]
      return back(alert: "The inbox was not connected.") if params[:error].present?

      rep = SalesRep.find(pending["rep"])
      tokens = ::Sales::GmailApi.exchange_code(params[:code], redirect_uri: superadmin_sales_inbox_callback_url)
      if (problem = ::Sales::Settings.address_problem(tokens["email"])) || tokens["refresh_token"].blank?
        ::Sales::GmailApi.revoke(tokens["access_token"])
        return back(alert: problem || "Google did not hand back a lasting connection. Try connecting again.")
      end

      rep.inbox_tokens = tokens.slice("access_token", "refresh_token", "expires_at")
      rep.update!(inbox_email: tokens["email"], inbox_status: "connected", inbox_error: nil, inbox_connected_at: Time.current, inbox_checked_at: Time.current)
      back "#{rep.inbox_email} is connected. #{rep.first_name}'s sales emails go out from it, and replies come back to the lead."
    rescue ::Sales::GmailApi::Error => e
      back alert: "The inbox was not connected: #{e.message}"
    end

    def disconnect
      begin
        ::Sales::GmailApi.revoke(@rep.inbox_tokens["refresh_token"]) if @rep.inbox_tokens["refresh_token"]
      rescue ::Sales::GmailApi::Error => e
        Rails.logger.warn("[Sales] revoke for #{@rep.name}: #{e.message}")
      end
      @rep.update!(inbox_credentials: nil, inbox_status: "none", inbox_error: nil)
      back "#{@rep.first_name}'s inbox is disconnected. Nothing goes out from it or comes in."
    end

    private

    def set_rep = @rep = SalesRep.find(params[:id])

    def back(notice = nil, alert: nil)
      redirect_to superadmin_sales_settings_path, notice: notice, alert: alert, status: :see_other
    end
  end
end
