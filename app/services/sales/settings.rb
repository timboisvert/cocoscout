# frozen_string_literal: true

module Sales
  # What has to be in place before a sales email can go out, and the switch
  # that stops them all.
  module Settings
    ADDRESS = "sales_mailing_address"
    PAUSED = "sales_paused"
    # Our own domains, which sales mail never goes out from.
    NEVER_FROM = %w[cocoscout.com].freeze

    module_function

    # The sales domain, a domain kept apart from cocoscout.com. It's in the
    # environment because the web servers have to know it to answer for it.
    def host = ENV["SALES_HOST"].to_s.strip.downcase.presence

    def mailing_address = SystemSetting.get(ADDRESS).to_s.strip.presence
    def mailing_address=(text)
      SystemSetting.set(ADDRESS, text.to_s.gsub(/\s*\r?\n\s*/, ", ").squish.first(300))
    end

    def paused = SystemSetting.get(PAUSED).presence&.then { |saved| JSON.parse(saved) }
    def paused? = paused.present?
    def pause!(because) = SystemSetting.set(PAUSED, { because: because, at: Time.current.iso8601 }.to_json)
    def resume! = SystemSetting.set(PAUSED, nil)

    # What is still missing, in words for the page; empty when it can send.
    def missing(rep)
      list = []
      list << "The sales domain isn't set up yet." if host.nil?
      list << "Enter our mailing address. The law requires it at the foot of every sales email." if mailing_address.nil?
      list << "Connect #{rep ? "#{rep.first_name}'s" : 'an'} inbox." unless rep&.inbox_connected?
      list
    end

    def ready?(rep) = missing(rep).empty?

    # Why an address can't send sales emails, or nil. cocoscout.com sends
    # tickets and sign-in codes, and a shared free inbox is nobody's own.
    def address_problem(email)
      domain = email.to_s.split("@").last.to_s.downcase
      return "Google didn't say which inbox that was. Try connecting again." if domain.blank?
      return "Addresses at cocoscout.com send tickets and sign-in codes, so sales emails never use them. Connect one on the sales domain." if NEVER_FROM.any? { |ours| domain == ours || domain.end_with?(".#{ours}") }
      return "Connect an inbox on the sales domain, not a free one." if Lead::FREE_MAIL.include?(domain)

      nil
    end

    # A link on the sales domain; ours until there is one.
    def url(path) = host ? "https://#{host}#{path}" : main_site(path)

    # On cocoscout.com, where people sign up.
    def main_site(path = "/")
      options = ActionMailer::Base.default_url_options || {}
      "#{options[:protocol] || 'https'}://#{[ options[:host] || 'cocoscout.com', options[:port] ].compact.join(':')}#{path}"
    end
  end
end
