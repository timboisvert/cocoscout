# frozen_string_literal: true

require "resolv"
require "ipaddr"
require "net/http"

# Whether a link in a newsletter opens (FollowerEmailCheck). It asks the
# address for its headers and reads nothing else.
#
# The address is one a manager typed, so this never lets the server be
# pointed at itself or at anything inside CocoScout's own network: only
# http and https on their usual ports, only hosts that resolve to public
# addresses, the connection made to the address that was checked, and each
# redirect checked again the same way.
module SafeLinkProbe
  Result = Struct.new(:ok, :note)

  TIMEOUT = 4
  HOPS = 3
  PRIVATE = %w[0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.0.0.0/24 192.168.0.0/16 198.18.0.0/15
               224.0.0.0/4 240.0.0.0/4 ::/128 ::1/128 fc00::/7 fe80::/10 ff00::/8 64:ff9b::/96 ::ffff:0:0/96].map { |range| IPAddr.new(range) }.freeze

  module_function

  def check(url, hops: HOPS)
    uri = URI.parse(url.to_s)
    return Result.new(false, "isn't a web address") unless uri.is_a?(URI::HTTP) && uri.host.present?
    return Result.new(false, "uses an unusual port") unless [ 80, 443 ].include?(uri.port)

    address = public_address(uri.host)
    return Result.new(false, "couldn't be found") unless address

    response = request(uri, address, Net::HTTP::Head)
    response = request(uri, address, Net::HTTP::Get) if [ 403, 405, 501 ].include?(response.code.to_i)
    code = response.code.to_i
    if (300..399).cover?(code) && response["location"].present?
      return Result.new(false, "redirects too many times") if hops <= 0

      return check(URI.join(uri, response["location"]).to_s, hops: hops - 1)
    end
    # Some sites turn away anything that isn't a browser; the page is there.
    return Result.new(true, nil) if code < 400 || [ 401, 403, 429 ].include?(code)

    Result.new(false, code == 404 ? "wasn't found (404)" : "answered with an error (#{code})")
  rescue URI::InvalidURIError
    Result.new(false, "isn't a web address")
  rescue Net::OpenTimeout, Net::ReadTimeout, Timeout::Error
    Result.new(false, "took too long to answer")
  rescue SocketError, SystemCallError, OpenSSL::SSL::SSLError, EOFError, Net::HTTPBadResponse => e
    Result.new(false, e.is_a?(OpenSSL::SSL::SSLError) ? "has a security certificate problem" : "couldn't be reached")
  end

  # The first address the host resolves to, when every address it resolves
  # to is a public one.
  def public_address(host)
    addresses = Resolv.getaddresses(host).map { |address| IPAddr.new(address) }
    return nil if addresses.empty? || addresses.any? { |address| PRIVATE.any? { |range| range.include?(address) } }

    addresses.first.to_s
  rescue IPAddr::InvalidAddressError, Resolv::ResolvError
    nil
  end

  def request(uri, address, verb)
    http = Net::HTTP.new(uri.host, uri.port)
    http.ipaddr = address
    http.use_ssl = uri.scheme == "https"
    http.open_timeout = TIMEOUT
    http.read_timeout = TIMEOUT
    request = verb.new(uri.request_uri.presence || "/")
    request["User-Agent"] = "CocoScout link check"
    request["Range"] = "bytes=0-0" if verb == Net::HTTP::Get
    http.start { |connection| connection.request(request) }
  end
end
