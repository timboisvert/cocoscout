# frozen_string_literal: true

# Words and pieces for an audition's page (1.5.3).
module AuditionPagesHelper
  # Settings' own sections, under Settings in the audition's list.
  # The five ways, as the New window and Settings say them.
  HOW = {
    "request" => [ "Their request is enough", "Profile, questions, and availability; you decide from that." ],
    "video" => [ "By video", "The video is the audition; no sessions." ],
    "in_person" => [ "In person", "You hold sessions and invite people." ],
    "choice" => [ "Their choice", "In person or by video, chosen on the form." ],
    "self_booked" => [ "They choose a session", "They book an in-person time on the form." ]
  }.freeze

  VIDEO_WITH_REQUEST = { "not_asked" => "Not asked for", "optional" => "Optional", "required" => "Required" }.freeze

  SETTINGS = { "dates" => "Dates and link", "how" => "How people audition", "reviewing" => "Reviewing", "emails" => "Emails", "delete" => "Delete this audition" }.freeze

  # [words, tone classes] for the audition's state.
  def audition_state_pill(audition)
    case audition.active ? audition.timeline_status : :closed
    when :upcoming then [ "Opens #{audition.opens_at.strftime('%B %-d')}", "bg-amber-100 text-amber-800" ]
    when :open then [ audition.closes_at ? "Open until #{audition.closes_at.strftime('%B %-d')}" : "Open", "bg-green-100 text-green-800" ]
    when :paused then [ "Paused", "bg-gray-100 text-gray-700" ]
    else [ "Closed", "bg-gray-100 text-gray-700" ]
    end
  end

  # The sections down the left of the audition's page.
  def audition_sections(audition, current, people_count: nil)
    people_count ||= audition.audition_requests.active.count
    sections = [ { key: :people, label: "People", path: manage_audition_path(audition), badge: people_count } ]
    sections << { key: :sessions, label: "Sessions", path: manage_audition_sessions_path(audition), badge: audition.audition_sessions.count } if audition.has_sessions?
    sections << { key: :form, label: "Form", path: manage_audition_form_path(audition) }
    sections << { key: :settings, label: "Settings", path: manage_audition_settings_path(audition) } if can_change_audition?
    sections.each { |section| section[:active] = section[:key] == current }
  end

  # "3 yes · 1 maybe", or nil with no votes.
  def audition_vote_words(row)
    return "No votes yet" unless row.votes?

    [ ("#{row.yes} yes" if row.yes.positive?), ("#{row.maybe} maybe" if row.maybe.positive?), ("#{row.no} no" if row.no.positive?) ].compact.join(" · ")
  end

  # Where someone stands with their session, true before and after it.
  def audition_sitting_words(sitting)
    over = sitting.audition_session.over?
    if sitting.declined? then over ? "Couldn’t make it" : "Can’t make it"
    elsif sitting.accepted? then over ? "Said they would come" : "Coming"
    elsif sitting.invited_at then over ? "Invited, never answered" : "Invited, no answer yet"
    else over ? "Never invited" : "Not invited yet"
    end
  end

  # The pill on a person's row: their stage, and for a decision what it was.
  def audition_row_pill(audition, row)
    words = AuditionPeople.stage_words(audition, row.stage)
    # In a session, and the invitation hasn't gone out yet.
    words = "In a session" if row.stage == "invited" && row.audition && row.audition.invited_at.nil? && !audition.auditions_by_self_booked?
    return [ words, "bg-gray-100 text-gray-700" ] unless row.decision

    what =
      if row.decision.not_this_time? then "Not this time"
      elsif row.decision.audition_decision_casts.any? then "Cast"
      elsif row.decision.audition_decision_pools.any? then "In a talent pool"
      elsif row.does.any? then "What they do"
      end
    tone = row.decision.notified? ? "bg-green-100 text-green-800" : "bg-amber-100 text-amber-800"
    [ [ words, what ].compact.join(" · "), tone ]
  end

  # A video link that plays in the page, or a link to it where it can't.
  # Words typed where the link goes ("No video at this time") are shown as
  # they were written, never as a link.
  def audition_video(url)
    return if url.blank?
    return tag.p(url.strip, class: "text-[15px] text-gray-700", data: { video_words: true }) unless url.strip.match?(%r{\A(https?://)?[^\s/]+\.[^\s]+\z}i)

    video = ProfileVideo.new(url: url)
    video.valid?
    src = video.embed_src
    if src
      tag.div(class: "overflow-hidden rounded-xl bg-gray-900 #{video.tall? ? 'mx-auto aspect-[9/16] max-h-[28rem]' : 'aspect-video'}") do
        tag.iframe(src: src, class: "h-full w-full", frameborder: "0", allowfullscreen: true, allow: ProfileVideo::PLAYER_ALLOW, loading: "lazy", title: "Audition video")
      end
    else
      link_to(url, target: "_blank", rel: "noopener noreferrer", class: "flex items-center justify-between gap-3 rounded-xl border border-gray-200 bg-gray-50 px-4 py-3 text-[15px] font-medium text-gray-900 hover:bg-gray-100") do
        safe_join([ tag.span("Watch the video on #{video.site_name}", class: "min-w-0 truncate"), tag.span("Opens in a new tab", class: "text-sm font-normal text-gray-600") ])
      end
    end
  end

  # The dates someone is asked about: the ones the audition names, or every
  # date to come. None for the organization's own audition.
  def audition_availability_shows(audition)
    return Show.none unless audition.production && audition.include_availability_section

    shows = audition.production.shows.where("date_and_time >= ?", Time.current).where(canceled: false)
    shows = shows.where(id: audition.availability_show_ids) if audition.availability_show_ids.present?
    shows.order(:date_and_time)
  end

  # What a decision did, in a sentence: "In Comic-Tease!'s talent pool. Cast on
  # January 15 as Fan Dancer."
  # (Named apart from MyHelper#audition_decision_words, the performer's
  # line, which every view would otherwise get.)
  def audition_decision_made(decision)
    return "Not this time." if decision.not_this_time?

    parts = []
    pools = decision.audition_decision_pools.map { |row| row.talent_pool.in_a_sentence }
    parts << "In #{pools.to_sentence}." if pools.any?
    casts = decision.audition_decision_casts.group_by(&:role).map do |role, rows|
      "#{rows.map { |r| r.show.date_and_time.strftime('%B %-d') }.to_sentence} as #{role.name}"
    end
    parts << "Cast on #{casts.join('; ')}." if casts.any?
    parts.any? ? parts.join(" ") : "Decided, with no talent pool or date."
  end
end
