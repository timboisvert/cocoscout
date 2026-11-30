# frozen_string_literal: true

module PublicApi
  module V1
    # The CocoScout API at api.cocoscout.com/v1 (plan: ~/.claude/plans/cocoscout-api.md).
    #
    # Every request carries a key (Authorization: Bearer cs_live_…). The key
    # names one organization, and everything below goes through it: never a
    # bare find. The organization must be on Pro; a read-only key can only
    # read. Writes may carry an Idempotency-Key, and a test key's writes are
    # tried and then undone (Api::TestMode). Every call is logged for the
    # key's page.
    #
    # Errors are always { error: { type, message } }, in plain sentences.
    class BaseController < ActionController::API
      include ActionController::HttpAuthentication::Token::ControllerMethods

      DEFAULT_LIMIT = 50
      MAX_LIMIT = 200

      class Error < StandardError
        attr_reader :status, :type

        def initialize(type, message, status: :unprocessable_content)
          super(message)
          @type = type
          @status = status
        end
      end

      rescue_from Error, with: :render_error
      rescue_from ActiveRecord::RecordNotFound do
        render_error(Error.new("not_found", "Nothing with that ID belongs to #{current_organization&.name || 'this organization'}.", status: :not_found))
      end
      rescue_from ActionController::ParameterMissing do |e|
        render_error(Error.new("missing_parameter", "#{e.param} is required.", status: :bad_request))
      end
      rescue_from ActiveRecord::RecordInvalid do |e|
        render_error(Error.new("invalid", e.record.errors.full_messages.to_sentence.presence || "That couldn't be saved."))
      end

      around_action :log_request
      before_action :authenticate_key!
      before_action :require_pro!
      before_action :require_write!, unless: -> { request.get? || request.head? }
      around_action :in_organization_time_zone
      around_action :idempotently, unless: -> { request.get? || request.head? }
      around_action :dry_run_for_test_keys, unless: -> { request.get? || request.head? }
      after_action :rate_limit_headers

      private

      attr_reader :current_key

      def current_organization = current_key&.organization

      def authenticate_key!
        # A call from the MCP server inside the app (Mcp::Tools) brings its
        # key in the Rack env; nothing outside the app can put one there.
        if (inside = request.env["cocoscout.api_key"]).is_a?(ApiKey) && !inside.revoked?
          @current_key = inside
          Current.organization = inside.organization
          Current.api_key = inside
          return
        end

        token = bearer_token
        raise Error.new("missing_key", "Send your API key as Authorization: Bearer cs_live_….", status: :unauthorized) if token.blank?

        @current_key = ApiKey.authenticate(token)
        raise Error.new("bad_key", "That API key isn't one CocoScout knows, or it was revoked.", status: :unauthorized) unless @current_key

        @current_key.touch_used!(request.remote_ip)
        Current.organization = @current_key.organization
        Current.api_key = @current_key
      end

      def bearer_token
        ActionController::HttpAuthentication::Token.token_and_options(request)&.first
      end

      def require_pro!
        return if current_organization.on_paid_plan?

        raise Error.new("pro_required",
                        "#{current_organization.name} isn't on Pro, so its API keys are paused. An owner can go Pro in Organization settings → Billing.",
                        status: :forbidden)
      end

      def require_write!
        return if current_key.write?

        raise Error.new("read_only_key", "This key is read-only. Create a read-and-write key in Organization settings → Integrations to make changes.",
                        status: :forbidden)
      end

      def in_organization_time_zone(&block)
        TimeZones.use(current_organization.time_zone, &block)
      end

      # A write with an Idempotency-Key gets the first answer again for a day.
      # The same key on a different request is refused.
      def idempotently
        key = request.headers["Idempotency-Key"].to_s.strip
        return yield if key.blank?
        raise Error.new("bad_idempotency_key", "Idempotency-Key can be at most 255 characters.", status: :bad_request) if key.length > 255

        digest = OpenSSL::Digest::SHA256.hexdigest([ request.method, request.path, request.raw_post ].join("\n"))
        record = current_key.idempotency_keys.find_or_create_by!(key: key) { |r| r.request_digest = digest }
        if record.request_digest != digest
          raise Error.new("idempotency_key_reused", "That Idempotency-Key was already used for a different request.", status: :unprocessable_content)
        end
        if record.response_status
          response.headers["Idempotent-Replayed"] = "true"
          return render(json: record.response_body, status: record.response_status)
        end

        yield
        record.update!(response_status: response.status, response_body: response.body) if response.status < 500
      rescue ActiveRecord::RecordNotUnique
        raise Error.new("in_progress", "A request with this Idempotency-Key is still being handled. Try again in a moment.", status: :conflict)
      end

      # A test key's write runs for real inside a transaction that's then
      # rolled back: the answer is exactly what a live key would get, and
      # nothing stays. Emails and jobs never leave (Api::TestMode).
      def dry_run_for_test_keys(&block)
        return yield unless current_key.test?

        Api::TestMode.dry_run(&block)
      end

      def log_request
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        yield
      ensure
        if current_key
          elapsed = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
          ApiRequest.create(api_key: current_key, organization: current_organization, method: request.method,
                            path: request.fullpath.truncate(500), status: response.status, duration_ms: elapsed, ip: request.remote_ip,
                            created_at: Time.current)
        end
      end

      # Rack::Attack's count for this key (config/initializers/rack_attack.rb).
      def rate_limit_headers
        data = request.env["rack.attack.throttle_data"]&.slice("api/key", "api/key/writes")&.values&.min_by { |d| d[:limit] - d[:count] }
        return unless data

        response.headers["RateLimit-Limit"] = data[:limit].to_s
        response.headers["RateLimit-Remaining"] = [ data[:limit] - data[:count], 0 ].max.to_s
        response.headers["RateLimit-Reset"] = (data[:period] - (data[:epoch_time] % data[:period])).to_s
      end

      def render_error(error)
        response.headers["WWW-Authenticate"] = %(Bearer realm="CocoScout") if error.status == :unauthorized
        render json: { error: { type: error.type, message: error.message } }, status: error.status
      end

      def render_one(object, status: :ok)
        render json: object, status: status
      end

      # A page of a list: { data, has_more, next }. Ordered by one or two
      # columns plus id; `after` is the last row's cursor.
      def paginate(scope, order: [ :id ], &present)
        limit = params[:limit].present? ? params[:limit].to_i.clamp(1, MAX_LIMIT) : DEFAULT_LIMIT
        arel = scope.klass.arel_table
        columns = (Array(order) - [ :id ]).map(&:to_s)
        scope = scope.reorder(*(columns.map { |c| arel[c].asc } + [ arel[:id].asc ]))
        if (cursor = decode_cursor(params[:after]))
          values = cursor.first(columns.size).map { |v| v.is_a?(String) && v.match?(/\A\d{4}-\d\d-\d\dT/) ? Time.iso8601(v) : v }
          # (a, b, id) > (x, y, z), spelled out so it stays Arel.
          condition = arel[:id].gt(cursor.last)
          columns.zip(values).reverse_each do |column, value|
            condition = arel[column].gt(value).or(arel[column].eq(value).and(condition))
          end
          scope = scope.where(condition)
        end
        rows = scope.limit(limit + 1).to_a
        more = rows.size > limit
        rows = rows.first(limit)
        last = rows.last
        render json: {
          data: rows.map(&present),
          has_more: more,
          next: more && last ? encode_cursor(columns.map { |c| last.public_send(c) } + [ last.id ]) : nil
        }
      end

      def encode_cursor(values)
        Base64.urlsafe_encode64(values.map { |v| v.respond_to?(:iso8601) ? v.iso8601(6) : v }.to_json, padding: false)
      end

      def decode_cursor(raw)
        return nil if raw.blank?

        JSON.parse(Base64.urlsafe_decode64(raw.to_s))
      rescue ArgumentError, JSON::ParserError
        raise Error.new("bad_cursor", "That `after` value isn't one CocoScout gave out.", status: :bad_request)
      end

      def time_param(name)
        raw = params[name]
        return nil if raw.blank?

        Time.zone.parse(raw.to_s) || raise(ArgumentError)
      rescue ArgumentError
        raise Error.new("bad_parameter", "#{name} must be a date or time, like 2026-12-01 or 2026-12-01T20:00:00-06:00.", status: :bad_request)
      end

      # ?embed_view= on shows and productions: which ticket widget
      # embed_html holds (Api::Presenters::EMBED_VIEWS).
      def embed_view
        view = params[:embed_view].presence
        return nil unless view
        return view if Api::Presenters::EMBED_VIEWS.include?(view) || view == "next"

        raise Error.new("bad_embed_view", "embed_view is one of #{Api::Presenters::EMBED_VIEWS.join(', ')}.", status: :bad_request)
      end

      def integer_param(name)
        raw = params[name]
        return nil if raw.blank?
        raise Error.new("bad_parameter", "#{name} must be a whole number.", status: :bad_request) unless raw.to_s.match?(/\A\d+\z/)

        raw.to_i
      end

      def body
        @body ||= begin
          parsed = request.raw_post.present? ? JSON.parse(request.raw_post) : {}
          raise Error.new("bad_json", "The request body must be a JSON object.", status: :bad_request) unless parsed.is_a?(Hash)

          ActionController::Parameters.new(parsed)
        rescue JSON::ParserError
          raise Error.new("bad_json", "The request body isn't valid JSON.", status: :bad_request)
        end
      end

      # The person CocoScout records as doing a write: the key's maker.
      def acting_user
        current_key.created_by_user
      end
    end
  end
end
