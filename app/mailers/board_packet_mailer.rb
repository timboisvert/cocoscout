# frozen_string_literal: true

# A nonprofit's board packet (BoardPacket), emailed to one person with the
# Board member role, the PDF attached. Its words are the seeded template
# "board_packet" (BooksTemplates).
class BoardPacketMailer < ApplicationMailer
  def packet(organization, month, user, sent_by = nil)
    packet = BoardPacket.new(organization, month)
    variables = { "recipient_name" => user.default_person&.first_name.presence || "there", "organization_name" => organization.name,
                  "month" => packet.month_name, "pages" => packet.pages.map(&:title).to_sentence,
                  "sender_name" => sent_by&.default_person&.name.presence || organization.name,
                  "books_url" => manage_money_board_url }
    attachments[packet.filename] = { mime_type: "application/pdf", content: BoardPacketPdf.new(packet).render }
    body = ContentTemplateService.render_body("board_packet", variables.transform_values { |value| ERB::Util.html_escape(value) })
    mail(to: user.email_address, subject: ContentTemplateService.render_subject("board_packet", variables),
         from: email_address_with_name("info@cocoscout.com", "#{organization.name} via CocoScout")) do |format|
      format.html { render html: body.html_safe, layout: "mailer" }
    end
  end
end
