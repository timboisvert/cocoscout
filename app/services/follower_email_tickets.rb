# frozen_string_literal: true

# Where a follower gets tickets for a date named in an email (Newsletters,
# step 3): the sender's own box office, the organization that sells the date
# under a contract (the date follows one of the seller's, Show#linked_show),
# or a link to another site. The same answer every other page gives
# (TicketLink, public), so an email never offers a date its seller has taken
# off sale. nil when there is nowhere to send them.
class FollowerEmailTickets
  # listing and profile: the seller's, when it sells on CocoScout. url: the
  # link to another site, when it doesn't. seller: the organization that
  # sells it, when that isn't the sender.
  Sold = Struct.new(:listing, :profile, :url, :seller, keyword_init: true) do
    def cocoscout? = listing.present?
  end

  def self.for(show, organization)
    sold_show = show.follows_contract? && show.linked_show ? show.linked_show : show
    seller = sold_show.production.organization
    profile = TicketingProfile.find_by(organization: seller)
    listing = sold_show.ticket_listing
    link = TicketLink.for(sold_show, public: true, listing: listing, profile: profile)
    other = seller.id == organization.id ? nil : seller
    if link.cocoscout? && profile && TicketsController::PUBLIC_STATUSES.include?(listing.status)
      Sold.new(listing: listing, profile: profile, seller: other)
    elsif link.outside?
      Sold.new(url: link.url, seller: other)
    end
  end

  # Whether any of these dates is sold on another site: its sales can't be
  # counted on the email's page.
  def self.any_elsewhere?(shows, organization)
    shows.any? { |show| (sold = self.for(show, organization)) && !sold.cocoscout? }
  end
end
