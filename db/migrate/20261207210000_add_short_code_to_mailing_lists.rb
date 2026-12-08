# frozen_string_literal: true

# A list's sign-up page moves to cocoscout.com/m/K7M2P (Tim, 2026-12-07: "We
# already have a key system ... slash M slash a five letter key. And then
# replace all the ones that exist"), a key from ShortKeyService like /s/, /c/,
# /t/, and /f/, instead of /follow/<ten characters>.
#
# Every list that already had an address gets its new key here. The old key
# stays in signup_key, read only so an address already printed or posted goes
# on to the new one. A list that never had an address gets its key the first
# time the address is needed (MailingList#short_code!).
#
# The keys are made here, the way WebsiteFormsShortCode made its own, so this
# reads none of the app's code and no table but mailing_lists.
class AddShortCodeToMailingLists < ActiveRecord::Migration[8.1]
  CHARSET = (("A".."Z").to_a + ("0".."9").to_a).freeze

  def up
    add_column :mailing_lists, :short_code, :string
    add_index :mailing_lists, :short_code, unique: true, where: "short_code IS NOT NULL"
    give_codes
  end

  # A new key for every list that has an old one and no new one yet.
  def give_codes
    taken = select_values("SELECT short_code FROM mailing_lists WHERE short_code IS NOT NULL")
    select_values("SELECT id FROM mailing_lists WHERE signup_key IS NOT NULL AND short_code IS NULL ORDER BY id").each do |id|
      code = nil
      loop do
        code = Array.new(5) { CHARSET.sample(random: SecureRandom) }.join
        break unless taken.include?(code)
      end
      taken << code
      execute("UPDATE mailing_lists SET short_code = #{quote(code)} WHERE id = #{id.to_i}")
    end
  end

  def down
    remove_index :mailing_lists, :short_code
    remove_column :mailing_lists, :short_code
  end
end
