# frozen_string_literal: true

# The check before an issue of The Scouting Report is sent: the same one a
# newsletter gets (FollowerEmailCheck: the subject, the pictures, the links,
# the size), drawn from the issue's own mailer, plus the two things an issue
# can't go without: CocoScout's mailing address, and a test of the words as
# they are now.
class ScoutingReportCheck < FollowerEmailCheck
  def items
    @items ||= [ subject, written, address, tested, pictures, *buttons, *links, size ].compact
  end

  private

  def html
    @html ||= begin
      message = ScoutingReportMailer.preview(@email, first_name: "Sam").message
      message.html_part ? message.html_part.body.decoded : message.body.decoded
    end
  end

  def address
    if ScoutingReport.postal_address
      Item.new(:ok, "CocoScout's mailing address is set.", ScoutingReport.postal_address)
    else
      Item.new(:fix, "Enter CocoScout's mailing address.", "Every copy carries it at its foot. It is entered on The Scouting Report's page on Superadmin.")
    end
  end

  def tested
    if ScoutingReport.tested?(@email)
      to = Array(@email.targets["tested_to"]).to_sentence
      Item.new(:ok, "A test of the issue as it is now was sent.", to.presence && "It went to #{to}.")
    elsif @email.targets["tested_digest"].present?
      Item.new(:fix, "Send a test of the issue as it is now.", "It has changed since the last test.")
    else
      Item.new(:fix, "Send a test first.", "A test goes to the superadmins before an issue goes to anyone.")
    end
  end

  # A button opens an address or a feature in the reader's own organization.
  def buttons
    blocks.filter_map do |block|
      next unless %w[button feature].include?(block["type"])

      somewhere = block["url"].present? || block["feature"].present?
      if block["type"] == "button" && (block["label"].blank? || !somewhere)
        Item.new(:look, "A button has no #{block['label'].blank? ? 'words' : 'link'}.", "It is left out of the issue until it has both.")
      elsif block["type"] == "feature" && block["label"].present? != somewhere
        Item.new(:look, "A feature's button has no #{block['label'].blank? ? 'words' : 'link'}.", "The feature goes out without a button until it has both.")
      end
    end
  end
end
