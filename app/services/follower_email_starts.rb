# frozen_string_literal: true

# The composer's starting points (newsletters plan, step 4): a new email
# begins as one of these, already laid out in blocks, with words from
# FollowerTemplates that the manager then makes their own. "Start from one
# you sent" copies an earlier email instead.
module FollowerEmailStarts
  # key => [name, the line under it, which shows it requests (nil for none)]
  STARTS = {
    "announce" => [ "Announce a show", "One show, large, with its poster and a tickets button.", :upcoming ],
    "this_month" => [ "This month", "Everything coming up in the next 30 days.", nil ],
    "just_added" => [ "Just added", "A date that has just gone on sale.", :upcoming ],
    "last_chance" => [ "Last chance", "A date that is close.", :upcoming ],
    "thank_you" => [ "Thank you for coming", "To the people who bought tickets, with what is coming next.", :recent ],
    "plain" => [ "A plain letter", "Your words, and nothing else to start.", nil ]
  }.freeze

  # A template on the new email page: something a new email can start from.
  # `params` is what its card posts to make the draft, `wants` says whether
  # it needs a date first (:upcoming or :recent), `source` is the small word
  # under its name, and `sketch` is the picture on its card: the kinds of
  # block it starts with, top to bottom.
  Template = Struct.new(:key, :name, :line, :source, :wants, :sketch, :params, keyword_init: true)

  SKETCHES = {
    "announce" => %i[text show], "this_month" => %i[text shows], "just_added" => %i[text show],
    "last_chance" => %i[text show], "thank_you" => %i[text shows], "plain" => %i[text]
  }.freeze

  module_function

  # Every template the new email page offers this organization, in the
  # order they are drawn: the starters, then a blank email. This is the one
  # list the page reads, so an organization's own saved templates are added
  # here (ahead of the starters, with `source: "Yours"` and the params their
  # card posts) and nowhere else.
  def templates(_organization)
    starters = STARTS.map do |key, (name, line, wants)|
      Template.new(key: key, name: name, line: line, source: "Starter", wants: wants, sketch: SKETCHES.fetch(key), params: { start: key })
    end
    starters + [ Template.new(key: "blank", name: "Blank", line: "An email with nothing in it yet.", source: "Nothing in it", wants: nil, sketch: [], params: { start: "blank" }) ]
  end

  def key?(key) = STARTS.key?(key.to_s)
  def needs_show?(key) = STARTS.dig(key.to_s, 2).present?

  # Lays the starting point out on a new draft. `show` for the ones about a
  # date.
  def lay_out(email, key, show: nil)
    key = key.to_s
    return blank(email) if key == "blank"

    key = "plain" unless key?(key) && (show || !needs_show?(key))
    organization = email.organization
    words = FollowerTemplates.render("follower_start_#{key}", variables_for(organization, show))
    email.subject = CGI.unescapeHTML(words[:subject].to_s).strip.presence
    blocks = [ block("text", "html" => words[:body].to_s) ]
    case key
    when "announce", "just_added", "last_chance"
      blocks << block("show", "show_id" => show.id, "words" => "")
    when "this_month"
      blocks << block("shows", "heading" => "Coming up", "mode" => "upcoming", "show_ids" => [], "days" => 30)
    when "thank_you"
      blocks << block("shows", "heading" => "Coming up next", "mode" => "upcoming", "show_ids" => [], "days" => 60)
      # To the people who came: FollowerAudience reads it.
      email.targets = email.targets.merge("list_ids" => [], "segment_ids" => [], "bought_production_ids" => [ show.production_id ])
    end
    email.blocks = blocks
    email
  end

  # "Start the email with these": the dates ticked on the new email page.
  # One date is a single large announcement; several are a lineup, in the
  # order they happen.
  def from_shows(email, shows)
    shows = shows.sort_by(&:date_and_time)
    return lay_out(email, "announce", show: shows.first) if shows.one?

    words = FollowerTemplates.render("follower_start_lineup", variables_for(email.organization, nil))
    email.subject = CGI.unescapeHTML(words[:subject].to_s).strip.presence
    email.blocks = [ block("text", "html" => words[:body].to_s),
                     block("shows", "heading" => "", "mode" => "pick", "show_ids" => shows.map(&:id), "days" => 30) ]
    email
  end

  # An email with nothing in it: no subject, no blocks.
  def blank(email)
    email.subject = nil
    email.blocks = []
    email
  end

  # "Start from one you sent": its subject, preview line, blocks, pictures,
  # and audience, as a new draft.
  def copy(email, from)
    email.subject = from.subject
    email.preheader = from.preheader
    email.targets = from.targets.except("resend_of_id")
    email.blocks = from.content_blocks.map { |block| block.except("legacy").merge("id" => EmailBlocks.new_id) }
    email.save!
    from.images.blobs.each { |blob| email.images.attach(blob) }
    email
  end

  def block(type, fields) = EmailBlocks.blank(type).merge(fields)

  def variables_for(organization, show)
    { first_name: "{{first_name}}", organization_name: organization.name,
      show_title: show ? (show.secondary_name.presence || show.production.name) : "",
      show_date: show ? show.date_and_time.strftime("%A, %B %-d") : "",
      show_time: show ? show.date_and_time.strftime("%-l:%M %p") : "" }
  end
end
