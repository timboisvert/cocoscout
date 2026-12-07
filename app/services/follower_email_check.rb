# frozen_string_literal: true

# The check before a newsletter is sent (newsletters plan, step 4): every
# link opens, every picture has a description, each show in it has
# somewhere to buy tickets, the reply address and mailing address are set,
# the subject isn't shouting, and the email is under the size Gmail cuts
# off. Nothing here stops a send by itself except what the sender already
# refuses (no subject, nothing written, no reply or mailing address).
class FollowerEmailCheck
  # state: :ok, :look (worth a look), or :fix (the email can't be sent yet)
  Item = Struct.new(:state, :title, :detail)

  GMAIL_CUTS_AT = 102_000
  LINKS_PROBED = 12

  def initialize(email, probe_links: !Rails.env.test?)
    @email = email
    @organization = email.organization
    @probe_links = probe_links
  end

  def items
    @items ||= [ subject, written, spots, details, pictures, *shows, *buttons, *links, size ].compact
  end

  def fixes = items.select { |item| item.state == :fix }
  def looks = items.select { |item| item.state == :look }
  def clear? = fixes.empty? && looks.empty?

  private

  def blocks = @blocks ||= @email.content_blocks

  def html
    @html ||= begin
      message = FollowerMailer.preview(@email, "Sam").message
      message.html_part ? message.html_part.body.decoded : message.body.decoded
    end
  end

  def subject
    words = @email.subject.to_s.strip
    return Item.new(:fix, "Add a subject.", nil) if words.blank?

    letters = words.gsub(/[^A-Za-z]/, "")
    if (letters.length >= 8 && letters == letters.upcase) || words.count("!") >= 3
      return Item.new(:look, "The subject is shouting.", "Capital letters and rows of exclamation marks send email to spam folders.")
    end
    return Item.new(:look, "The subject is long.", "Most inboxes show about 60 characters. This one is #{words.length}.") if words.length > 90

    Item.new(:ok, "The subject reads well.", nil)
  end

  def written
    @email.written? ? nil : Item.new(:fix, "Write something first.", "The email has no blocks with anything in them.")
  end

  # An email started from a template with a marked spot for words written
  # each time (NewsletterTemplateFill), while the spot is still empty.
  def spots
    return nil unless NewsletterTemplateFill.empty_spot?(@email)

    Item.new(:fix, "Write your words in the marked spot.", "This email was started from a template with a spot for your own words, and the spot is still empty.")
  end

  def details
    return nil if @organization.nil? || FollowerEmailSender.details?(@organization)

    Item.new(:fix, "Add where replies go and your mailing address.", "Both are in Newsletters settings, under Replies and mailing address.")
  end

  def pictures
    images = blocks.select { |block| %w[image feature].include?(block["type"]) && block["image_id"].present? }
    return nil if images.empty?

    missing = images.count { |block| block["alt"].blank? }
    return Item.new(:ok, images.one? ? "The picture has a description." : "Every picture has a description.", nil) if missing.zero?

    Item.new(:look, missing == 1 ? "A picture has no description." : "#{missing} pictures have no description.",
             "Someone who can't see pictures hears the description read out, and it shows when pictures are switched off.")
  end

  def shows
    return [] unless @organization

    @email.shows.filter_map do |show|
      name = "#{show.secondary_name.presence || show.production.name} on #{show.date_and_time.strftime('%A, %B %-d')}"
      if show.date_and_time < Time.current
        Item.new(:look, "#{name} has already happened.", "Its block still shows in the email.")
      elsif show.canceled
        Item.new(:look, "#{name} is canceled.", "Take its block out before you send.")
      elsif FollowerEmailTickets.for(show, @organization).nil?
        Item.new(:look, "#{name} has nowhere to buy tickets yet.", "Its block goes out without a button.")
      end
    end
  end

  def buttons
    blocks.filter_map do |block|
      case block["type"]
      when "button"
        Item.new(:look, "A button has no #{block['label'].blank? ? 'words' : 'link'}.", "It is left out of the email until it has both.") if block["label"].blank? || block["url"].blank?
      when "discount"
        Item.new(:look, "The discount code isn't tied to a date.", "Choose a date and the button applies the code for the reader.") if block["code"].present? && block["show_id"].blank?
      end
    end
  end

  # Every link that leaves CocoScout. Our own pages are made by the email
  # itself.
  def links
    urls = html.scan(/<a\b[^>]*?\bhref="([^"]+)"/i).flatten.map { |url| CGI.unescapeHTML(url) }
               .select { |url| url.match?(%r{\Ahttps?://}i) }.uniq
               .reject { |url| own_host?(url) }
    return [] if urls.empty? || !@probe_links

    results = urls.first(LINKS_PROBED).map { |url| Thread.new { [ url, SafeLinkProbe.check(url) ] } }.map(&:value)
    broken = results.reject { |_, result| result.ok }
    return [ Item.new(:ok, urls.one? ? "The link opens." : "Every link opens.", nil) ] if broken.empty?

    broken.map { |url, result| Item.new(:look, "A link #{result.note}.", url) }
  end

  def own_host?(url)
    host = URI.parse(url).host.to_s.downcase
    host == "cocoscout.com" || host.end_with?(".cocoscout.com") || host == ActionMailer::Base.default_url_options[:host].to_s.downcase
  rescue URI::InvalidURIError
    false
  end

  def size
    bytes = html.bytesize
    return Item.new(:ok, "The email is small enough for Gmail to show whole.", nil) if bytes < GMAIL_CUTS_AT

    Item.new(:look, "The email is long enough that Gmail cuts it off.", "Gmail hides everything past about 102 KB behind a link. This email is #{(bytes / 1000.0).round} KB.")
  end
end
