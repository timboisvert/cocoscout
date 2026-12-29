# frozen_string_literal: true

module Sales
  # A sales email as it leaves: its words as HTML (rich text as it was
  # written, or plain words as simple paragraphs whose links press), the
  # same words as a plain part, and the headers that let a mail app
  # unsubscribe in one click. No picture and no tracking: what counts is a
  # reply. Words turns a body into either part.
  class Message
    def self.raw(email, rep, footer: nil, unsubscribe: nil, after: nil)
      words = [ Words.text(email.body), footer ].compact.join("\n\n")
      mail = Mail.new(charset: "UTF-8")
      mail.from = Mail::Address.new.tap { |address| address.address = rep.inbox_email; address.display_name = rep.sender_name }.format
      mail.to = email.to_email
      mail.subject = email.subject
      mail.date = Time.current
      mail.message_id = "<#{SecureRandom.uuid}@#{rep.inbox_email.split('@').last}>"
      if after&.message_id_header.present?
        mail.in_reply_to = after.message_id_header
        mail.references = after.message_id_header
      end
      if unsubscribe
        mail.header["List-Unsubscribe"] = "<#{unsubscribe}>, <mailto:#{rep.inbox_email}?subject=stop>"
        mail.header["List-Unsubscribe-Post"] = "List-Unsubscribe=One-Click"
      end
      mail.text_part = Mail::Part.new { content_type("text/plain; charset=UTF-8"); body(words) }
      markup = html(email.body, footer)
      mail.html_part = Mail::Part.new { content_type("text/html; charset=UTF-8"); body(markup) }
      mail
    end

    def self.html(body, footer = nil)
      page = %(<div style="font-family:Arial,Helvetica,sans-serif;font-size:15px;line-height:1.5;color:#111827">#{Words.html(body)}</div>)
      page += %(<div style="font-family:Arial,Helvetica,sans-serif;font-size:12px;line-height:1.5;color:#6b7280;margin-top:24px">#{paragraphs(footer, quiet: true)}</div>) if footer
      page
    end

    # quiet: the unsubscribe link as a word, since its address is long.
    def self.paragraphs(text, quiet: false)
      text.to_s.split(/\n{2,}/).map do |paragraph|
        safe = ERB::Util.html_escape(paragraph).to_str
        safe = quiet ? safe.gsub(%r{unsubscribe here: (https?://\S+)}, '<a href="\1" style="color:#6b7280">unsubscribe here</a>') : safe
        safe = safe.gsub(%r{(?<!")\bhttps?://[^\s<"]+[^\s<".,;:!?)]}) { |url| %(<a href="#{url}">#{url.sub(%r{\Ahttps?://}, '')}</a>) }
        %(<p style="margin:0 0 14px">#{safe.gsub("\n", '<br>')}</p>)
      end.join
    end
  end
end
