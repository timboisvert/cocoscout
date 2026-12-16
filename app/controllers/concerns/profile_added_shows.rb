# frozen_string_literal: true

# My Profile, Upcoming shows: the shows elsewhere a performer adds
# themselves (OutsideShow). Part of ProfileController, so it is always about
# one of the signed-in account's own profiles (@person).
module ProfileAddedShows
  extend ActiveSupport::Concern

  included do
    rate_limit to: 40, within: 10.minutes, only: %i[add_show change_show], by: -> { Current.user&.id || request.remote_ip }
  end

  def add_show = save_added_show(nil)

  # Their own words, while nobody else is in it (OutsideShow#theirs_to_change?).
  def change_show
    outside = added_show.outside_show
    return head(:not_found) unless outside.theirs_to_change?(@person)

    save_added_show(outside)
  end

  # They leave it; it goes when nobody is in it any more.
  def remove_show
    mine = added_show
    outside = mine.outside_show
    name = outside.title
    OutsideShow.transaction do
      mine.destroy!
      outside.destroy! if outside.outside_show_people.reload.none?
    end
    redirect_to helpers.profile_editor_path(@person, "shows"), notice: "#{name} was removed.", status: :see_other
  end

  def update_added_show_visibility
    added_show.update!(hidden: params[:value] != "1")
    respond_to do |format|
      format.turbo_stream { render turbo_stream: upcoming_shows_streams }
      format.any { head :ok }
    end
  end

  private

  # The list again after a date is hidden or shown, and what the page says
  # about the public profile, which can have opened or closed.
  def upcoming_shows_streams
    [ turbo_stream.replace("upcoming-shows", partial: "profile/upcoming_shows", locals: { person: @person.reload }), *public_profile_streams ]
  end

  def added_show = @person.outside_show_people.find_by!(outside_show_id: params[:outside_show_id])

  def save_added_show(editing)
    add = OutsideShowAdd.new(@person, params.permit(:name, :venue_id, :room_name, :date, :time, :tickets_url, :same, place: Venue::PLACE_FIELDS.map(&:to_sym) + [ :private_home ]), editing: editing)
    case add.save
    when :asks
      render json: { asks: add.candidates.map { |one| { value: one.key, line: "#{one.name} · #{one.at.strftime('%A, %B %-d, %-l:%M %p')}" } },
                     words: (add.candidates.many? ? "#{add.candidates.size} shows at #{add.venue_name} on that night are already here." : "A show at #{add.venue_name} on that night is already here.") }
    when :invalid then render json: { errors: add.errors }, status: :unprocessable_content
    else
      flash[:notice] = editing ? "Your show was saved." : "Your show was added."
      render json: { path: helpers.profile_editor_path(@person, "shows") }
    end
  end
end
