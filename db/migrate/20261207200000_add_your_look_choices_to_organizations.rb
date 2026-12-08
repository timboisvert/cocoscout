# frozen_string_literal: true

# Your look (the Newsletters redesign, page 23): the choices the look of an
# organization's emails gains. Every one is empty, or switched on, for the
# organizations that exist, which is the email they send today: the logo
# centered, the gray page behind it, headings in the same lettering as the
# words, and the website, social, and ticket page links at the foot.
class AddYourLookChoicesToOrganizations < ActiveRecord::Migration[8.1]
  def change
    add_column :organizations, :email_header_align, :string
    add_column :organizations, :email_page_color, :string
    add_column :organizations, :email_heading_font, :string
    add_column :organizations, :email_footer_links, :boolean, default: true, null: false
    add_column :organizations, :email_footer_tickets, :boolean, default: true, null: false
    # When the organization was given its first templates of its own
    # (NewsletterTemplate.made_for!): once, so one it deletes stays deleted.
    add_column :organizations, :newsletter_templates_made_at, :datetime
  end
end
