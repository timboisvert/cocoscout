# frozen_string_literal: true

# "Worth an email" on the Newsletters home (newsletters plan, step 8): up to
# three quiet rows, each a reason to write to the main list today, with a
# button that starts the email already laid out.
#
#   new dates   a production whose tickets went on sale in the last seven
#               days, on CocoScout (the organization's own box office, or
#               the seller's for a date under a contract), with a new date
#               that no email of the last ninety days names. Starts "Just added".
#   slow        a date three to fourteen days away, on sale on CocoScout,
#               with a known number of seats and under 40% of them taken,
#               that no email sent in the last seven days named. Starts
#               "Last chance". One row per production: its soonest such date,
#               and a production with one has no "new dates" row beside it.
#
# Each row says who the email would go to and what it would use or cost
# (FollowerEmailAllowance). A row is gone once an email was started from it
# (follower_emails.suggestion_key) or "Not now" was chosen
# (organizations.newsletter_suggestions_dismissed). A date sold on another
# site is never suggested: nothing here knows how it is selling.
class NewsletterSuggestions
  MOST = 3
  NEW_WITHIN = 7.days
  SLOW_FROM = 3.days
  SLOW_TO = 14.days
  SLOW_UNDER = 0.4
  NAMED_WITHIN = 90.days
  SENT_WITHIN = 7.days
  DISMISSED_KEPT = 200

  Row = Struct.new(:key, :headline, :line, :cost_line, :start, :show_id, :production_id, keyword_init: true)

  def self.for(organization) = new(organization).rows

  # "Not now": the row doesn't come back.
  def self.dismiss!(organization, key)
    key = key.to_s.first(80)
    return if key.blank?

    organization.with_lock do
      kept = (Array(organization.newsletter_suggestions_dismissed) - [ key ] + [ key ]).last(DISMISSED_KEPT)
      organization.update_column(:newsletter_suggestions_dismissed, kept)
    end
  end

  def initialize(organization, now: Time.current)
    @organization = organization
    @now = now
  end

  def rows
    return [] if shows.empty? || reach.zero?

    # One row per production: a date that is close comes before its new dates.
    slow = slow_rows
    found = slow + new_rows(except: slow.map(&:production_id))
    gone = Array(@organization.newsletter_suggestions_dismissed).to_set +
           @organization.follower_emails.where(suggestion_key: found.map(&:key)).pluck(:suggestion_key)
    found.reject { |row| gone.include?(row.key) }.first(MOST).each { |row| row.cost_line = cost_line }
  end

  private

  # The organization's dates still to come.
  def shows
    @shows ||= Show.joins(:production).includes(:production, :ticket_listing, linked_show: :ticket_listing)
                   .where(productions: { organization_id: @organization.id }, canceled: false)
                   .where(date_and_time: @now..(@now + 240.days)).order(:date_and_time).limit(150).to_a
  end

  # The listing a date is sold from on CocoScout right now, or nil.
  def listing_for(show)
    @listings ||= {}
    return @listings[show.id] if @listings.key?(show.id)

    sold = FollowerEmailTickets.for(show, @organization)
    listing = sold&.cocoscout? ? sold.listing : nil
    @listings[show.id] = listing&.selling?(@now) ? listing : nil
  end

  # A cheap first look, before FollowerEmailTickets is asked.
  def raw_listing(show) = show.follows_contract? && show.linked_show ? show.linked_show.ticket_listing : show.ticket_listing

  def slow_rows
    close = shows.select { |show| show.date_and_time.between?(@now + SLOW_FROM, @now + SLOW_TO) && raw_listing(show) }
    close.group_by(&:production_id).values.filter_map do |dates|
      show = dates.find do |date|
        next false if sent_lately.include?(date.id)

        listing = listing_for(date)
        capacity = listing&.inventory&.capacity
        capacity.to_i.positive? && listing.inventory.taken < capacity * SLOW_UNDER
      end
      next unless show

      inventory = listing_for(show).inventory
      Row.new(key: "slow-#{show.id}", start: "last_chance", show_id: show.id, production_id: show.production_id,
              headline: "#{title(show)} on #{day(show)} has plenty of seats left",
              line: "It is #{days_away(show)} away, and #{inventory.taken} of its #{inventory.capacity} seats are taken.")
    end
  end

  def new_rows(except: [])
    fresh = shows.select do |show|
      listing = raw_listing(show)
      listing && !except.include?(show.production_id) &&
        (listing.on_sale_at || listing.created_at).between?(@now - NEW_WITHIN, @now) && !named.include?(show.id)
    end
    fresh.group_by(&:production_id).values.filter_map do |dates|
      dates = dates.select { |date| listing_for(date) }
      next if dates.empty?

      days = dates.first(3).map { |date| day(date) }.uniq
      Row.new(key: "new-#{dates.first.id}", start: "just_added", show_id: dates.first.id, production_id: dates.first.production_id,
              headline: "Tickets for #{dates.first.production.name} just went on sale",
              line: "#{days.to_sentence}#{', and more dates' if dates.size > 3} #{days.one? && dates.size <= 3 ? "isn't" : "aren't"} in any of your emails yet.")
    end
  end

  # Dates an email of the last ninety days names by choice, drafts too (in
  # a draft, a block that lists everything coming up doesn't count as naming
  # a date), and every date in an email that went out in the last seven days.
  def named
    @named ||= recent_emails.flat_map { |email| chosen_show_ids(email) }.to_set + sent_lately
  end

  # Dates in an email that went out in the last seven days, however the
  # email came to hold them.
  def sent_lately
    @sent_lately ||= recent_emails.select { |email| email.sent_at && email.sent_at >= @now - SENT_WITHIN }
                                  .flat_map { |email| EmailBlocks.show_ids_in(email) }.to_set
  end

  def recent_emails
    @recent_emails ||= @organization.follower_emails.newsletters.where(updated_at: (@now - NAMED_WITHIN)..).order(updated_at: :desc).limit(200).to_a
  end

  def chosen_show_ids(email)
    EmailBlocks.for(email).flat_map do |block|
      case block["type"]
      when "show", "discount" then [ block["show_id"] ]
      when "shows" then block["mode"] == "upcoming" ? [] : Array(block["show_ids"])
      else []
      end
    end.compact.map(&:to_i)
  end

  # Who an email to the main list would reach.
  def reach
    @reach ||= MailingList.main_for!(@organization).followers.emailable.count
  end

  # "It would go to 412 people and use 412 of your included emails."
  def cost_line
    @cost_line ||= begin
      allowance = FollowerEmailAllowance.new(@organization)
      people = "#{delimited(reach)} #{reach == 1 ? 'person' : 'people'}"
      if !allowance.allows?(reach)
        packs = allowance.blocks_needed(reach)
        "It would go to #{people}. You have #{delimited(allowance.left)} #{allowance.left == 1 ? 'email' : 'emails'} left, so sending it would take " \
          "#{packs == 1 ? '1 more pack' : "#{packs} more packs"} of #{delimited(FollowerEmailBlock::EMAILS)} emails, #{dollars(packs * allowance.price_cents)}."
      elsif allowance.paid_part(reach).zero?
        "It would go to #{people} and use #{delimited(reach)} of your included emails."
      else
        "It would go to #{people} and cost #{dollars(allowance.cost_cents(reach))}, from the emails you have paid for."
      end
    end
  end

  def title(show) = show.secondary_name.presence || show.production.name
  def day(show) = show.date_and_time.strftime("%A, %B %-d")

  def days_away(show)
    days = ((show.date_and_time.to_date - @now.to_date).to_i)
    "#{days} #{days == 1 ? 'day' : 'days'}"
  end

  def delimited(number) = ActiveSupport::NumberHelper.number_to_delimited(number)
  def dollars(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)
end
