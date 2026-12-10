# frozen_string_literal: true

module My
  # Sync my calendar (Tim, 2026-12-10): a person's CocoScout dates on their
  # own calendar. Two ways, side by side: Google Calendar connected with
  # Google's own sign-in (CocoScout makes one calendar there and keeps it, as
  # it does for an organization), and a private link for Apple Calendar,
  # Outlook, and others. Under them, the switches for what goes on it, whose
  # dates, and how each event reads. A switch saves as it is flipped.
  class CalendarSyncController < ApplicationController
    SESSION_KEY = :my_calendar_oauth

    before_action :set_calendar, except: :callback

    # Whether a return from Google's sign-in was started here, by this
    # browser: the routes ask, so the organization's callback keeps every
    # other one.
    def self.started?(request)
      pending = request.session[SESSION_KEY]
      state = request.params[:state].to_s
      pending.is_a?(Hash) && state.present? && ActiveSupport::SecurityUtils.secure_compare(pending["state"].to_s, state)
    end

    def show
      @choices = @calendar.choices
      @feed_url = calendar_feed_url(token: @calendar.feed_token, format: :ics)
      @subscribe_url = @feed_url.sub(/\Ahttps?:/, "webcal:")
      @event_count = @calendar.events.count
      # Their next date, titled as it will be on their calendar.
      @preview = @calendar.entries(from: Time.current, to: PersonalCalendarSync::AHEAD.from_now).min_by(&:starts_at)
    end

    def update
      settings = @calendar.settings.dup
      settings["kinds"] = PersonalCalendar::KINDS.keys.index_with { |kind| params.dig(:kinds, kind) == "1" }
      settings["title"] = PersonalCalendar::TITLE_PARTS.keys.index_with { |key| params.dig(:title, key) == "1" }
      # Only what is switched off is kept, so a group joined later is on.
      # "Whose dates" is only on the page with a second profile or a group.
      if params[:entities].present?
        settings["entities"] = @calendar.choices.default_entities.reject { |key| params.dig(:entities, key) == "1" }.index_with { false }
      end
      @calendar.update!(settings: settings)
      @calendar.request_sync!
      redirect_to my_calendar_sync_path, notice: @calendar.on_google? ? "Saved. Your Google calendar is being brought up to date." : "Saved."
    end

    def connect
      if (problem = GoogleCalendarApi.setup_problem)
        return redirect_to my_calendar_sync_path, alert: problem
      end

      state = SecureRandom.hex(16)
      session[SESSION_KEY] = { "state" => state }
      redirect_to GoogleCalendarApi.authorize_url(state: state, redirect_uri: manage_google_calendar_callback_url), allow_other_host: true
    end

    # Back from Google (the routes send it here only when the state matches).
    def callback
      session.delete(SESSION_KEY)
      if params[:error].present?
        return redirect_to my_calendar_sync_path, alert: "Google Calendar did not connect: #{params[:error].to_s.tr('_', ' ')}"
      end

      tokens = GoogleCalendarApi.exchange_code(params[:code], redirect_uri: manage_google_calendar_callback_url)
      if tokens["refresh_token"].blank?
        return redirect_to my_calendar_sync_path, alert: "Google did not hand back a lasting connection. Try connecting again."
      end

      calendar = PersonalCalendar.for(Current.user)
      # The calendar from the last connection is kept if this account still
      # has it (PersonalCalendarSync#take_calendar!); otherwise a new one.
      previous_calendar_id = calendar.calendar_id
      calendar.settings = calendar.settings.except("calendar_id", "calendar_name").merge("account_email" => tokens["email"])
      calendar.connect!(tokens: tokens.slice("access_token", "refresh_token", "expires_at"))
      calendar.events.delete_all
      kept = PersonalCalendarSync.new(calendar).take_calendar!(previous_calendar_id) == :kept
      PersonalCalendarSyncJob.perform_later(calendar.id)
      notice = if kept
        "Connected again. CocoScout is keeping the same calendar, \"#{calendar.calendar_name}\", and bringing it up to date."
      else
        "Connected. CocoScout made the calendar \"#{calendar.calendar_name}\" in your Google account, and your dates are on their way to it."
      end
      redirect_to my_calendar_sync_path, notice: notice
    rescue GoogleCalendarApi::Error => e
      redirect_to my_calendar_sync_path, alert: "Google Calendar did not connect: #{e.message}"
    end

    def sync
      return redirect_to my_calendar_sync_path, alert: "Connect Google Calendar first." unless @calendar.on_google?

      @calendar.request_sync!(force: true)
      redirect_to my_calendar_sync_path, notice: "Writing every date to your Google calendar again. Give it a minute."
    end

    def disconnect
      if @calendar.on_google?
        GoogleCalendarGrant.release(@calendar)
        @calendar.disconnect!
      end
      redirect_to my_calendar_sync_path,
                  notice: "Google Calendar is disconnected. The calendar stays in your Google account as it is; CocoScout no longer changes it."
    end

    # The old link stops working at once: any calendar subscribed to it has
    # to be given the new one.
    def new_link
      @calendar.new_feed_token!
      redirect_to my_calendar_sync_path, notice: "You have a new link. The old one no longer works, so add the new one to your calendar."
    end

    private

    def set_calendar
      @calendar = PersonalCalendar.for(Current.user)
    end
  end
end
