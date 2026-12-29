# frozen_string_literal: true

# The pieces every Sales page in Superadmin is drawn with: a card, a row, a
# pill, and a tile.
module SalesHelper
  SALES_PILLS = {
    gray: "bg-slate-100 text-slate-600", pink: "bg-pink-100 text-pink-700", blue: "bg-blue-100 text-blue-700", green: "bg-emerald-100 text-emerald-700", amber: "bg-amber-100 text-amber-800"
  }.freeze
  STAGE_COLORS = { "chosen" => :pink, "emailing" => :pink, "talking" => :blue, "signed_up" => :green, "selling" => :green }.freeze
  SALES_INPUT = "w-full px-3 py-2.5 bg-white border border-gray-300 rounded-lg text-base sm:text-[15px] text-gray-900 placeholder-gray-500 focus:outline-none focus:ring-2 focus:ring-pink-500 focus:border-pink-500"
  SALES_LABEL = "block text-sm font-semibold text-gray-900 mb-1.5"

  def sales_input = SALES_INPUT
  def sales_label = SALES_LABEL

  def sales_card(title, sub: nil, right: nil, flush: false, **attributes, &block)
    tag.section(class: "bg-white border border-gray-200 rounded-xl mb-4", **attributes) do
      tag.div(class: "flex flex-wrap items-center justify-between gap-x-3 gap-y-2 px-4 sm:px-5 py-3 bg-slate-50 border-b border-gray-200 rounded-t-xl") do
        tag.div(class: "min-w-0") { safe_join([ tag.h2(title, class: "text-[15px] font-semibold text-gray-900"), (tag.p(sub, class: "text-sm text-gray-600") if sub) ].compact) } +
          (right ? tag.div(right, class: "flex flex-wrap items-center gap-2") : "".html_safe)
      end + tag.div(capture(&block), class: flush ? "divide-y divide-gray-100" : "px-4 sm:px-5 py-4")
    end
  end

  # A row in a flush card: what it is, a line about it, and what can be done.
  def sales_row(title, sub = nil, path: nil, **attributes, &block)
    tag.div(class: "flex flex-wrap items-center gap-x-4 gap-y-2 px-4 sm:px-5 py-3", **attributes) do
      name = path ? link_to(title, path, class: "font-semibold text-gray-900 hover:underline break-words") : tag.span(title, class: "font-semibold text-gray-900 break-words")
      tag.div(class: "min-w-0 flex-1 basis-48") { safe_join([ tag.p(name, class: "text-[15px]"), (tag.p(sub, class: "text-sm text-gray-600 break-words") if sub.present?) ].compact) } +
        (block ? tag.div(capture(&block), class: "flex items-center gap-2 flex-wrap") : "".html_safe)
    end
  end

  def sales_pill(text, color = :gray)
    tag.span(text, class: "inline-flex items-center rounded-full px-2.5 py-0.5 text-[13px] font-semibold whitespace-nowrap #{SALES_PILLS.fetch(color)}")
  end

  def sales_stage(lead) = sales_pill(lead.stage_name, STAGE_COLORS.fetch(lead.stage, :gray))

  def sales_tiles(*tiles)
    tag.div(class: "grid grid-cols-2 lg:grid-cols-4 gap-3 mb-4") do
      safe_join(tiles.map do |label, value, sub|
        tag.div(class: "bg-white border border-gray-200 rounded-xl px-4 py-3 min-w-0") do
          safe_join([ tag.p(label, class: "text-sm text-gray-600"), tag.p(value, class: "text-[26px] leading-tight coustard-regular text-gray-900"), (tag.p(sub, class: "text-[13px] text-gray-500") if sub.present?) ].compact)
        end
      end)
    end
  end

  def sales_top(text, *crumbs, links: [], &block)
    crumbs = [ [ "Superadmin", superadmin_path ], *([ [ "Sales", superadmin_sales_path ] ] unless text == "Sales"), *crumbs ]
    render(partial: "shared/notice", locals: { notice: notice, alert: alert }) +
      render(partial: "shared/top_menu", locals: { breadcrumbs: crumbs, text: text, links: links, extra_buttons: (capture(&block) if block) })
  end

  def sales_week_words(day) = "#{pluralize(day.sent_this_week, 'email')} sent this week, of #{day.week_most} at most"

  def sales_week_hint(day)
    day.full_because || "New emails written by hand in the inbox count too. Answers don't."
  end

  # A button that opens a window on the page.
  def sales_opens(text, modal_id, variant: "secondary", size: "small", **options)
    render("shared/button", text: text, variant: variant, size: size, type: :button, data: { controller: "modal", action: "click->modal#open", modal_id: modal_id }, **options)
  end

  # A window with a form in it: the shared sheet, with Cancel and one pink
  # button that sends the form.
  def sales_window(id, title, submit:, url:, method: :post, **form, &block)
    form_id = "#{id}-form"
    footer = render("shared/button", text: "Cancel", variant: "secondary", size: "medium", type: :button, data: { action: "click->modal#close" }) +
             render("shared/button", text: submit, variant: "primary", size: "medium", type: :submit, form_id: form_id)
    render(layout: "shared/sheet", locals: { id: id, title: title, footer: footer }) do
      form_with(url: url, method: method, id: form_id, data: { turbo_action: "replace" }, class: "space-y-4", **form) { |_| capture(&block) }
    end
  end

  def sales_field(label, id, hint: nil, &block)
    tag.div { safe_join([ tag.label(label, for: id, class: SALES_LABEL), capture(&block), (tag.p(hint, class: "mt-1.5 text-sm text-gray-600") if hint) ].compact) }
  end

  def sales_money(cents)
    amount = number_to_currency(cents.to_i.abs / 100.0)
    cents.to_i.negative? ? "− #{amount}" : amount
  end

  def sales_day(date) = date.strftime(date.year == Date.current.year ? "%A, %B %-d" : "%A, %B %-d, %Y")
  def sales_date(date) = date.strftime("%B %-d, %Y")
  def sales_time(time) = "#{sales_day(time)}, #{time.strftime('%-l:%M %p')}"

  # An email's words on the page, links working and nothing else.
  def sales_mail_words(text, classes: "mt-2.5")
    # Rich text (Sales::Words): as it was written, in the editor's own styles.
    if Sales::Words.rich?(text)
      return tag.div(class: "sales-rich trix-content break-words #{classes}") { Sales::Words.html(text).gsub(/ style="[^"]*"/, "").gsub("<a ", '<a class="text-blue-700 underline" target="_blank" rel="noopener" ').html_safe }
    end

    safe_join(text.to_s.split(/\n{2,}/).map do |paragraph|
      tag.p(class: "#{classes} break-words") { simple_lines(paragraph) }
    end)
  end

  # A first email with the place its sentence goes marked in pink, so the
  # page can show the sentence there as it is written (sales-sentence).
  def sales_words_with_sentence(body, mark, sentence)
    pink = tag.mark(sentence.presence || "Your sentence goes here.", class: "bg-pink-100 text-inherit rounded px-0.5", data: { sales_sentence_target: "words" })
    sales_mail_words(body).to_str.gsub(mark) { pink }.html_safe
  end

  # What the page says is next for a lead in a list.
  def sales_next(lead, email = nil)
    if lead.next_step.present? then [ lead.next_step, (sales_time(lead.next_step_at) if lead.next_step_at) ].compact.join(", ")
    elsif lead.stage.in?(Lead::WRITTEN_TO) && email then "Email #{email.step} goes out #{email.due_on <= Date.current ? 'today' : sales_day(email.due_on)}"
    elsif lead.stage == "chosen" then lead.email ? "Its first email is yours to approve" : "No email. Call them"
    elsif lead.stage == "not_now" && lead.write_again_on then "Write again in #{lead.write_again_on.strftime('%B')}"
    else "Nothing yet"
    end
  end

  # A lead's website as a link, when it's an address a browser can open.
  def sales_website(lead)
    address = lead.website.to_s.strip
    uri = URI.parse(address.match?(%r{\Ahttps?://}i) ? address : "https://#{address}")
    return address unless uri.is_a?(URI::HTTP) && uri.host.to_s.include?(".")

    tag.a(Lead.domain_of(address) || address, href: uri.to_s, target: "_blank", rel: "noopener", class: "underline")
  rescue URI::InvalidURIError
    address
  end

  private

  def simple_lines(paragraph)
    safe = ERB::Util.html_escape(paragraph).to_str
    safe = safe.gsub(%r{unsubscribe here: (https?://\S+)}, '<a href="\1" class="underline" target="_blank" rel="noopener">unsubscribe here</a>')
    safe.gsub(%r{(?<!")https?://[^\s<"]+[^\s<".,;:!?)]}) { |url| %(<a href="#{url}" class="text-blue-700 underline break-all" target="_blank" rel="noopener">#{url.sub(%r{\Ahttps?://}, '')}</a>) }.gsub("\n", "<br>").html_safe
  end
end
