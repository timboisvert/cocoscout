# frozen_string_literal: true

require "rails_helper"

# A script that asks a question and waits for the answer (confirmDialog, a
# fetch) can no longer read which button was pressed: the browser clears
# event.currentTarget once the click has been handled, so anything read from
# it after an `await` is read from nothing, and the action stops with an
# error after the person has said yes. Seven Remove buttons did exactly that
# from the day the in-page question replaced the browser's own (a credit, a
# credit section, training, a video, a person on the audition casting board,
# a person in an audition session). Read what was pressed first, then wait.
RSpec.describe "Scripts read the pressed button before they wait" do
  METHOD = /\A\s{2,8}(?:async\s+)?[A-Za-z_]\w*\s*\([^)]*\)\s*\{\s*\z/
  NOT_A_METHOD = /\A\s*(?:if|for|while|switch|catch)\b/
  PRESSED = /\b(?:event|e|evt)\.currentTarget\b/

  it "never reads event.currentTarget after an await" do
    late = Dir[Rails.root.join("app/javascript/**/*.js")].sort.flat_map do |file|
      lines = File.readlines(file, chomp: true, encoding: "UTF-8")
      starts = lines.each_index.select { |at| lines[at].match?(METHOD) && !lines[at].match?(NOT_A_METHOD) } + [ lines.size ]
      starts.each_cons(2).flat_map do |from, to|
        waited = (from...to).find { |at| lines[at].match?(/\bawait\b/) }
        next [] unless waited

        ((waited + 1)...to).select { |at| lines[at].match?(PRESSED) }
                           .map { |at| "#{Pathname(file).relative_path_from(Rails.root)}:#{at + 1} #{lines[at].strip}" }
      end
    end

    expect(late).to be_empty, "Read the pressed button before the await:\n#{late.join("\n")}"
  end
end
