# frozen_string_literal: true

# A test key's writes are undone (Api::TestMode). While one runs, nothing
# leaves: every job (mail deliveries included) is dropped before it's
# enqueued, and an email sent on the spot is never delivered.
ActiveSupport.on_load(:active_job) do
  before_enqueue do |_job|
    throw :abort if Api::TestMode.on?
  end
end

module ApiTestModeMailInterceptor
  def self.delivering_email(message)
    message.perform_deliveries = false if Api::TestMode.on?
  end
end

ActiveSupport.on_load(:action_mailer) do
  register_interceptor(ApiTestModeMailInterceptor)
end
