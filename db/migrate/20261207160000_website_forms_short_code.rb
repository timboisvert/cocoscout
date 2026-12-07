# frozen_string_literal: true

# A website form posts to cocoscout.com/f/K7M2P (Tim, 2026-12-07: "rather
# https://cocoscout.com/f/<key>"), a key from ShortKeyService like /s/, /c/,
# and /t/, instead of /forms/<a long token>. Forms made before this get a
# new key here; nothing outside localhost had one yet.
class WebsiteFormsShortCode < ActiveRecord::Migration[8.1]
  CHARSET = (("A".."Z").to_a + ("0".."9").to_a).freeze

  def up
    rename_column :website_forms, :token, :short_code

    taken = []
    select_values("SELECT id FROM website_forms ORDER BY id").each do |id|
      code = nil
      loop do
        code = Array.new(5) { CHARSET.sample(random: SecureRandom) }.join
        break unless taken.include?(code)
      end
      taken << code
      execute("UPDATE website_forms SET short_code = #{quote(code)} WHERE id = #{id.to_i}")
    end
  end

  def down
    rename_column :website_forms, :short_code, :token
  end
end
