# frozen_string_literal: true

require "net/http"

# The standard form of an address someone typed ("2134 W 18th, chicago" is
# "2134 W 18th St, Chicago, IL 60608"), from the US Census Bureau: free, and
# for the United States only. nil when it doesn't know the address or can't
# be reached; the address then stands as it was typed. Never used for
# someone's home: that address goes nowhere.
class AddressLookup
  ENDPOINT = "https://geocoding.geo.census.gov/geocoder/locations/onelineaddress"
  # Letters that stay capitals when an address is put in ordinary case.
  DIRECTIONS = %w[N S E W NE NW SE SW].freeze

  def self.standard(address1:, city:, state:, postal_code:)
    new([ address1, city, state, postal_code ].compact_blank.join(", ")).standard
  end

  def initialize(address)
    @address = address
  end

  # { address1:, city:, state:, postal_code: }, or nil.
  def standard
    return nil if @address.blank?

    matches = fetch.to_h.dig("result", "addressMatches").to_a
    parts = matches.first.to_h["matchedAddress"].to_s.split(",").map(&:strip)
    return nil if parts.size != 4 || parts.any?(&:blank?)

    { address1: ordinary_case(parts[0]), city: ordinary_case(parts[1]), state: parts[2].upcase, postal_code: parts[3] }
  end

  private

  def fetch
    # Specs never reach the network; one that is about this stubs it.
    return nil if Rails.env.test?

    uri = URI(ENDPOINT)
    uri.query = URI.encode_www_form(address: @address, benchmark: "Public_AR_Current", format: "json")
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 3, read_timeout: 5) do |http|
      http.request(Net::HTTP::Get.new(uri, "User-Agent" => "CocoScout/1.0", "Accept" => "application/json"))
    end
    JSON.parse(response.body) if response.is_a?(Net::HTTPSuccess)
  rescue StandardError => e
    Rails.logger.warn("[AddressLookup] #{e.class}: #{e.message}")
    nil
  end

  def ordinary_case(text)
    text.split.map { |word| DIRECTIONS.include?(word) ? word : word.downcase.sub(/\A[a-z]/, &:upcase) }.join(" ")
  end
end
