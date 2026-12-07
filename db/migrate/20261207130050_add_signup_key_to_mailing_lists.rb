# frozen_string_literal: true

# A list's own sign-up page (newsletters plan, step 8) is at /follow/<key>.
# The key is kept on the list, so a printed QR code keeps working for as
# long as the list exists. It is made the first time the page is asked for
# (MailingList#signup_key!), so nothing here reads the app's own code.
class AddSignupKeyToMailingLists < ActiveRecord::Migration[8.1]
  def change
    add_column :mailing_lists, :signup_key, :string
    add_index :mailing_lists, :signup_key, unique: true, where: "signup_key IS NOT NULL"
  end
end
