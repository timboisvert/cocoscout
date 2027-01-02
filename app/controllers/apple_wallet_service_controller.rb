# frozen_string_literal: true

# Apple's web service for passes (1.7 plan §5): the five addresses an iPhone
# calls, by Apple's own names and answers, so a pass in Wallet stays true.
# A phone registers for a pass it holds, is sent an empty notice when the
# ticket changes (WalletPassApplePushJob), asks which of its passes changed,
# and fetches each one. A pass proves itself with the token inside it
# ("Authorization: ApplePass <token>"); listing changed passes needs none,
# as Apple defines it.
class AppleWalletServiceController < ActionController::API
  before_action :require_pass, only: %i[register unregister latest]

  # Nothing lives at the service's own address; it's there to be named in a pass.
  def root = head(:no_content)

  def register
    registration = @pass.registrations.find_or_initialize_by(device_library_identifier: params[:device])
    created = registration.new_record?
    registration.push_token = params[:pushToken].to_s
    return head(:bad_request) unless registration.save

    head(created ? :created : :ok)
  rescue ActiveRecord::RecordNotUnique
    head :ok
  end

  def unregister
    @pass.registrations.where(device_library_identifier: params[:device]).delete_all
    head :ok
  end

  # The passes on this phone that changed since the tag it was last given.
  def updated
    passes = WalletPass.joins(:registrations).where(wallet_pass_registrations: { device_library_identifier: params[:device] })
    since = params[:passesUpdatedSince].to_s
    passes = passes.where("wallet_passes.changed_at > ?", Time.zone.at(Rational(since.to_i, 1_000_000))) if since.match?(/\A\d+\z/)
    rows = passes.distinct.pluck(:serial, :changed_at)
    return head(:no_content) if rows.empty?

    render json: { serialNumbers: rows.map(&:first), lastUpdated: rows.map(&:last).max.strftime("%s%6N") }
  end

  def latest
    since = request.headers["If-Modified-Since"].presence && (Time.httpdate(request.headers["If-Modified-Since"]) rescue nil)
    return head(:not_modified) if since && @pass.changed_at.to_i <= since.to_i

    response.headers["Last-Modified"] = @pass.changed_at.httpdate
    send_data WalletPasses::ApplePass.new(@pass).to_pkpass, type: WalletPasses::ApplePass::PKPASS, disposition: "inline"
  end

  # What a phone couldn't do with a pass of ours, in its own words.
  def log
    Array(params[:logs]).first(20).each { |line| Rails.logger.warn("Apple Wallet: #{line.to_s.first(500)}") }
    head :ok
  end

  private

  def require_pass
    return head(:unauthorized) unless WalletPasses.apple? && params[:pass_type] == WalletPasses::Apple.pass_type_id

    token = request.headers["Authorization"].to_s[/\AApplePass (.+)\z/, 1].to_s
    @pass = WalletPass.find_by(serial: params[:serial])
    head :unauthorized unless @pass && ActiveSupport::SecurityUtils.secure_compare(@pass.auth_token, token)
  end
end
