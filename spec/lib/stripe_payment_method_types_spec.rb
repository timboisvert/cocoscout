# frozen_string_literal: true

require "rails_helper"

# Stripe's API version 2026-09-30.endive (the stripe gem from 20.0.0) no
# longer takes `payment_method_types` when a PaymentIntent, SetupIntent, or
# Checkout Session is made: "The `payment_method_types` parameter is no
# longer supported." `allowed_payment_method_types` replaced it. The specs
# stub Stripe, so only this catches a call that sends the old name.
RSpec.describe "Stripe payment method types" do
  it "never sends payment_method_types to Stripe" do
    sent = /(?<![\w"'])payment_method_types:/
    comment_line = /\A\s*#/
    offenders = Rails.root.glob("{app,lib}/**/*.rb").flat_map do |path|
      path.each_line.with_index(1).filter_map do |line, number|
        next if line.match?(comment_line)

        "#{path.relative_path_from(Rails.root)}:#{number}: #{line.strip}" if line.match?(sent)
      end
    end

    expect(offenders).to be_empty, "Send allowed_payment_method_types:\n#{offenders.join("\n")}"
  end
end
