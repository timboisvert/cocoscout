# frozen_string_literal: true

module Api
  # A test key's writes (ApiKey mode "test"): the request runs for real inside
  # a transaction that's then rolled back, so the answer is what a live key
  # would get and nothing stays. While it runs, no job is enqueued and no
  # email is sent (config/initializers/api_test_mode.rb), and anything that
  # would reach outside CocoScout (a refund to a card) stops short of it:
  # those actions check Api::TestMode.on? themselves.
  module TestMode
    module_function

    def on? = Current.api_dry_run == true

    def dry_run
      Current.api_dry_run = true
      ActiveRecord::Base.transaction(requires_new: true) do
        yield
        raise ActiveRecord::Rollback
      end
    ensure
      Current.api_dry_run = false
    end
  end
end
