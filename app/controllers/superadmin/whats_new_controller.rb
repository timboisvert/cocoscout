# frozen_string_literal: true

module Superadmin
  # What's new, written: the items, with who saw, opened, and dismissed each,
  # and the launch pages an item can open (LaunchPage).
  class WhatsNewController < FinancesController
    # Dates on these pages, and the time an item is set to show.
    ZONE = "Central Time (US & Canada)"

    before_action :set_item, only: %i[edit update destroy take_down]

    def index
      @items = WhatsNewItem.newest_first.to_a
      @counts = %w[seen_at opened_at dismissed_at].index_with { |what| WhatsNewView.where.not(what => nil).group(:whats_new_item_id).count }
      @pages = LaunchPage.all
      @showing = @items.select(&:showing?).select(&:page).group_by(&:launch_page)
    end

    def new
      page = LaunchPage.find(params[:launch_page])
      @item = WhatsNewItem.new(opens: page ? "launch_page" : "nothing", launch_page: page&.key)
    end

    def create
      @item = WhatsNewItem.new(item_params.merge(created_by: Current.user))
      save_item(:new)
    end

    def edit; end

    def update
      # One that is showing, or that has sent its notification, never sends another.
      keep = @item.showing? || @item.notified_at ? %i[notify] : []
      @item.assign_attributes(item_params.except(*keep))
      save_item(:edit)
    end

    # The item as a reader would see it, from what is in the form now, and
    # what pressing Show it now would do.
    def preview
      @item = WhatsNewItem.new(item_params)
      render partial: "superadmin/whats_new/preview", locals: { item: @item }
    end

    # Out of What's new, and kept here as a draft.
    def take_down
      @item.update_columns(shows_at: nil, updated_at: Time.current)
      redirect_to superadmin_whats_new_path, notice: "\"#{@item.title}\" isn't showing anymore. It is a draft now."
    end

    def destroy
      @item.destroy!
      redirect_to superadmin_whats_new_path, notice: "\"#{@item.title}\" was deleted."
    end

    private

    def set_item = @item = WhatsNewItem.find(params[:id])

    def item_params
      given = params.fetch(:whats_new_item, {}).permit(:title, :body, :audience, :opens, :launch_page, :place, :web_address, :button_text, :second_button_text,
                                                       :second_place, :second_web_address, :icon, :on_home, :home_days, :home_days_other, :notify)
      other = given.delete(:home_days_other)
      given[:home_days] = other if given[:home_days] == "other"
      given
    end

    # Which button was pressed: show it now, on a date, or keep it as a draft.
    # "save" leaves the date of one that is showing or scheduled as it is.
    def save_item(form)
      case params[:show]
      when "now" then @item.shows_at = Time.current
      when "date" then @item.shows_at = chosen_time || (return refuse(form, "Choose a date and a time."))
      when "draft" then @item.shows_at = nil
      end
      return refuse(form) unless @item.save

      notify_when_it_shows
      redirect_to superadmin_whats_new_path, notice: saved_words
    end

    def refuse(form, words = nil)
      @item.errors.add(:shows_at, words) if words
      render form, status: :unprocessable_content
    end

    def chosen_time
      ActiveSupport::TimeZone[ZONE].parse(params[:shows_at].to_s)
    rescue ArgumentError
      nil
    end

    def notify_when_it_shows
      return unless @item.notify? && @item.notified_at.nil? && @item.shows_at

      WhatsNewNotifyJob.set(wait_until: [ @item.shows_at, Time.current ].max).perform_later(@item.id, @item.shows_at.to_i)
    end

    def saved_words
      return "Saved as a draft." if @item.draft?
      return "It shows #{helpers.whats_new_time(@item.shows_at)}." if @item.scheduled?

      @item.saved_change_to_shows_at? ? "It is showing in What's new now." : "Saved."
    end
  end
end
