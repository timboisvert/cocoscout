# frozen_string_literal: true

require "builder"

# The ticket sitemap (the 1.7 plan's §1, Google, step 2): /sitemap.xml is an
# index with one sitemap per organization that sells tickets, and each of
# those lists the organization's box office page, its productions' ticket
# pages, and every public date's own page (Ticketing::Sitemap says which).
# robots.txt names the index, beside the mics one (Mics::SitemapsController).
#
# Every address is on the one host the pages name as their own
# (canonical_address): cocoscout.com, never www.
class TicketSitemapsController < ApplicationController
  allow_unauthenticated_access

  XMLNS = "http://www.sitemaps.org/schemas/sitemap/0.9"

  def index
    profiles = Ticketing::Sitemap.profiles.to_a
    lastmods = Ticketing::Sitemap.lastmods(profiles)

    render xml: document { |xml|
      xml.sitemapindex(xmlns: XMLNS) do
        profiles.each do |profile|
          xml.sitemap do
            xml.loc address(ticket_sitemap_path(org: profile.slug))
            xml.lastmod lastmods.fetch(profile.organization_id).utc.iso8601
          end
        end
      end
    }
  end

  # One organization's pages. Only its current address, with its box office
  # enabled, has a sitemap.
  def organization
    profile = Ticketing::Sitemap.profiles.find_by!(slug: params[:org].to_s)

    render xml: document { |xml|
      xml.urlset(xmlns: XMLNS) do
        Ticketing::Sitemap.new(profile).rows.each do |row|
          xml.url do
            xml.loc address(page_path(profile, row))
            xml.lastmod row.lastmod.utc.iso8601
          end
        end
      end
    }
  end

  private

  def document
    xml = ::Builder::XmlMarkup.new(indent: 2)
    xml.instruct!(:xml, version: "1.0", encoding: "UTF-8")
    yield xml
    xml.target!
  end

  def address(path) = helpers.canonical_address(path)

  def page_path(profile, row)
    case row.kind
    when :box_office then tickets_box_office_path(org: profile.slug)
    when :production then helpers.ticket_production_path(profile, row.record)
    when :date then tickets_event_path(org: profile.slug, event: row.record.slug)
    end
  end
end
