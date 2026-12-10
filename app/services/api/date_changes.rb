# frozen_string_literal: true

module Api
  # Moving or canceling a date through the API (Tim, 2026-12-09: back for
  # dates with no cast, staff, or contract). It is the app's own cancel-or-move
  # underneath: a DateChange, applied by ShowChangePlan::Apply, so ticket
  # sales stop, buyers are refunded or emailed the new time, and the change
  # is on record in CocoScout like one made on the page.
  #
  # A date that touches people the manager has to choose about (cast, staff,
  # a contract, people signed up, a class's students) is never changed here:
  # the pages in CocoScout put each of them in front of whoever makes the
  # change, with the words they'll get (Tim, 2026-11-26).
  module DateChanges
    module_function

    def error(type, message, status: :unprocessable_content) = PublicApi::V1::BaseController::Error.new(type, message, status: status)

    # Raises unless this date can be moved or canceled through the API.
    def check!(show, kind)
      raise error("already_canceled", "That date is already canceled.") if show.canceled?
      raise error("in_the_past", "That date has already happened.") if show.date_and_time < Time.current

      touched = touches(show)
      return if touched.empty?

      raise error("change_in_cocoscout",
                  "That date has #{touched.to_sentence}, so it's #{kind == 'move' ? 'moved' : 'canceled'} in CocoScout, where each of them is notified.")
    end

    # What a date has that only the pages in CocoScout handle.
    def touches(show)
      plan = ShowChangePlan.new(draft(show, "cancel"))
      contract = show.space_rental_id.present? || (show.follows_contract? && !show.released_from_contract?) || plan.following_copies.any?
      [ ("a contract" if contract), ("cast" if plan.cast.any?), ("staff" if plan.staff.any?),
        ("people signed up" if plan.signups.registrations.any?), ("students" if show.course_offering_id.present?) ].compact
    end

    # The card orders a cancel refunds, and how much.
    def refunding(show)
      card = ShowChangePlan.new(draft(show, "cancel")).buyers.card
      { orders: card.size, cents: card.sum(&:cents) }
    end

    # A tool's own words for the buyers' email: plain text, one paragraph.
    def note(value)
      text = ShowChangePlan::BuyerWords.clean_note(value)
      limit = ShowChangePlan::BuyerWords::NOTE_LIMIT
      raise error("bad_parameter", "note_to_buyers can be at most #{limit} characters.", status: :bad_request) if text.length > limit

      text.presence
    end

    # later: the refunds go to cards one at a time, so with any to make the
    # change runs in DateChangeApplyJob, as it does from the page.
    def cancel!(show, by:, later:, note: nil)
      refunds = refunding(show)
      change = draft(show, "cancel", by: by)
      change.choices = { "buyers_body" => ShowChangePlan::BuyerWords.with_note(:cancel, note) } if note
      apply!(change, by: by, later: later).merge(refunding_orders: refunds[:orders], refunding_cents: refunds[:cents])
    end

    def move!(show, by:, starts_at:, ends_at:, location:, room:, email_buyers:, note: nil)
      change = draft(show, "move", by: by)
      change.move = { "date" => starts_at.to_date.iso8601, "starts" => starts_at.strftime("%H:%M"), "ends" => ends_at.strftime("%H:%M"),
                      "location_id" => location&.id, "location_space_id" => room&.id }
      change.choices = { "buyers_email" => email_buyers }
      change.choices["buyers_body"] = ShowChangePlan::BuyerWords.with_note(:move, note) if note
      dest = ShowChangePlan::Moves.destinations(change).first
      if dest.ends_only?
        # Only how long it runs: nothing moves and nobody needs notifying.
        show.update!(duration_minutes: dest.duration_minutes)
        return { kind: "move", status: "done", done: [ "The date runs #{dest.duration_minutes} minutes now." ] }
      end
      raise error("nothing_to_change", "That's when and where the date already is.") unless dest.moves?

      change.summary = { "moved" => [ { "show_id" => show.id, "was" => dest.was_starts.iso8601, "now" => dest.now_starts.iso8601 } ] }
      apply!(change, by: by, later: false)
    end

    def draft(show, kind, by: nil)
      production = show.production
      DateChange.new(organization: production.organization, production: production, show: show, kind: kind, scope: "this",
                     show_ids: [ show.id ], also_show_ids: [], created_by_user: by)
    end

    def apply!(change, by:, later:)
      plan = ShowChangePlan.new(change)
      change.assign_attributes(status: "applying", applied_at: Time.current, steps: ShowChangePlan::Review.new(change, plan).planned_steps)
      change.save!
      if later
        DateChangeApplyJob.perform_later(change.id, by&.id)
        return present(change, status: "working")
      end

      ShowChangePlan::Apply.call(change, by: by)
      change.reload
      dates = change.step(:dates)
      raise error("cannot_change", dates&.dig("detail").presence || "CocoScout couldn't change that date.") unless dates && dates["status"] == "done"

      present(change, status: change.open_problems.any? ? "done_with_problems" : "done")
    end

    def present(change, status:)
      {
        id: change.id, kind: change.kind, status: status,
        done: change.steps.select { |s| s["status"] == "done" }.filter_map { |s| s["detail"].presence || s["label"] },
        problems: change.open_problems.map { |p| [ p["label"], p["detail"] ].compact_blank.join(" ") },
        url: Api::Presenters.url(:manage_date_change_url, id: change.id)
      }
    end
  end
end
