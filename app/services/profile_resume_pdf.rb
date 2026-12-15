# frozen_string_literal: true

require "prawn"

# The résumé a performer's profile makes (bytes): one letter page, or as many
# as it needs, drawn from what their public profile shows and nothing else.
# Their name, what they do and where, their union and who represents them,
# the address of their public profile, and their main headshot; then their
# credits by section, their training, and their skills. It leaves out
# whatever the performer keeps off their public profile, and never carries
# an email address or a phone number: the address of the profile is how
# someone reaches them. Made when it is asked for and never stored, so it is
# always what the profile says today. The files a performer uploads
# (ProfileResume) are separate and stay theirs.
class ProfileResumePdf
  include PdfHelpers

  INK = "111827"
  BODY = "374151"
  LINE = "d1d5db"
  NAME_FONT = Rails.root.join("vendor/fonts/Coustard-Regular.ttf")
  # The screen Tim approved is a letter page 816 wide; a PDF's is 612, so
  # every size here is the screen's times 0.75.
  SIDE = 48
  TOP = 42
  FOOT = 40          # room kept at the foot of every page for its last line
  SIZE = 12
  LEADING = 3
  PHOTO = [ 78, 97.5 ].freeze
  CREDIT_COLUMNS = [ 2, 1.4, 1.6 ].freeze
  TRAINING_COLUMNS = [ 2, 3 ].freeze
  GUTTER = 12

  # address: the profile's address as people say it, "cocoscout.com/danamorris".
  def initialize(person, address:, today: Date.current)
    @person = person
    @address = address
    @today = today
  end

  def self.filename(person)
    "#{person.name.to_s.parameterize.presence || "performer"}-resume.pdf"
  end

  # Whether there is anything to put under the name.
  def anything?
    credit_lists.any? || training.any? || skills.any?
  end

  # Whether it is worth a button for a visitor: a page with three skills on it
  # is not a résumé (Tim, 2026-12-15). Its owner can open it from the first
  # line, and its address works whenever there is anything on it.
  ENOUGH = 3
  def enough?
    credit_lists.sum { |_, credits| credits.size } + training.size >= ENOUGH
  end

  def render
    Prawn::Fonts::AFM.hide_m17n_warning = true
    pdf = Prawn::Document.new(page_size: "LETTER", margin: [ TOP, SIDE, TOP + FOOT, SIDE ],
                              info: { Title: winansi("#{@person.name}: résumé"), Author: winansi(@person.name) })
    pdf.font_families.update("Coustard" => { normal: NAME_FONT.to_s }) if NAME_FONT.exist?
    pdf.default_leading LEADING
    pdf.fill_color INK

    heading(pdf)
    credit_lists.each do |name, credits|
      section(pdf, name || "Credits")
      credits.each do |credit|
        row(pdf, CREDIT_COLUMNS, [ [ credit.title, :bold, INK ], [ credit.role, :normal, INK ], [ credit.location, :normal, BODY ] ])
      end
    end
    if training.any?
      section(pdf, "Training")
      training.each do |credit|
        what = credit.program.presence || credit.institution
        where = [ (credit.institution if credit.program.present?), credit.location.presence, years(credit) ].compact.join(", ")
        row(pdf, TRAINING_COLUMNS, [ [ what, :bold, INK ], [ where, :normal, BODY ] ])
      end
    end
    if skills.any?
      section(pdf, "Skills")
      pdf.text winansi("#{skills.map(&:skill_name).join(", ")}."), size: SIZE, color: INK
    end
    foot(pdf)
    pdf.render
  end

  private

  def credit_lists
    @credit_lists ||= ProfileCreditLists.for(@person)
  end

  def training
    @training ||= @person.training_credits_visible? ? @person.training_credits.order(:position, :id).to_a : []
  end

  def skills
    @skills ||= @person.profile_skills_visible? ? @person.profile_skills.to_a : []
  end

  def years(credit)
    return "#{credit.year_start} to now" if credit.ongoing?
    return credit.year_start.to_s if credit.year_end.blank? || credit.year_end == credit.year_start

    "#{credit.year_start} to #{credit.year_end}"
  end

  # The name and the lines under it on the left, the headshot on the right,
  # and a rule under both.
  def heading(pdf)
    photo = headshot
    top = pdf.cursor
    width = pdf.bounds.width - (photo ? PHOTO[0] + 18 : 0)
    pdf.bounding_box([ 0, top ], width: width) do
      name_font = pdf.font_families.key?("Coustard") && winansi(@person.name) == @person.name.to_s ? "Coustard" : "Helvetica"
      pdf.font(name_font) { pdf.text winansi(@person.name), size: 31.5, leading: 0, color: INK }
      pdf.move_down 3
      pdf.text winansi(@person.headline_line), size: 13.5, color: BODY if @person.headline_line
      standing = [ @person.union_status.presence, (@person.representation.present? ? "Represented by #{@person.representation}" : nil) ].compact.join(" · ")
      pdf.text winansi(standing), size: SIZE, color: BODY if standing.present?
      pdf.text winansi(@address), size: SIZE, style: :bold, color: INK
    end
    bottom = pdf.cursor
    if photo
      pdf.image StringIO.new(photo), at: [ pdf.bounds.width - PHOTO[0], top ], fit: PHOTO
      bottom = [ bottom, top - PHOTO[1] ].min
    end
    pdf.move_cursor_to bottom - 14
    pdf.stroke_color INK
    pdf.line_width 1.5
    pdf.stroke_horizontal_rule
    pdf.line_width 1
    pdf.move_down 4
  end

  # The main headshot as a JPEG, or nothing when there is none or it can't
  # be read: a résumé with no picture is still a résumé.
  def headshot
    photo = @person.primary_headshot
    return nil unless photo&.image&.attached?

    photo.picture(resize_to_fill: [ 416, 520 ], format: :jpg).processed.download
  rescue StandardError => error
    Rails.logger.warn("ProfileResumePdf: no headshot for person #{@person.id} (#{error.class})")
    nil
  end

  def section(pdf, name)
    pdf.move_down 14
    # A heading is never left alone at the foot of a page.
    pdf.start_new_page if pdf.cursor < 48
    pdf.text winansi(name.to_s.upcase), size: SIZE, style: :bold, character_spacing: 1.1, color: INK
    pdf.move_down 2
  end

  # One line of a list, in columns; a long name wraps inside its column and
  # the row is as tall as its tallest cell. cells: [[text, style, color], ...]
  def row(pdf, shares, cells)
    usable = pdf.bounds.width - GUTTER * (shares.size - 1)
    widths = shares.map { |share| usable * share / shares.sum }
    texts = cells.map { |text, _style, _color| winansi(text.to_s.squish) }
    height = texts.each_with_index.map { |text, index|
      text.empty? ? 0 : pdf.height_of(text, width: widths[index], size: SIZE, style: cells[index][1])
    }.max.to_f
    height = pdf.height_of("X", size: SIZE) if height.zero?
    pdf.start_new_page if pdf.cursor < height
    top = pdf.cursor
    left = 0
    texts.each_with_index do |text, index|
      unless text.empty?
        pdf.fill_color cells[index][2]
        pdf.text_box text, at: [ left, top ], width: widths[index], height: height + 2, size: SIZE, style: cells[index][1]
      end
      left += widths[index] + GUTTER
    end
    pdf.fill_color INK
    pdf.move_cursor_to top - height - 3
  end

  # At the foot of every page: where the rest is, and the month this was made.
  def foot(pdf)
    pdf.repeat(:all) do
      pdf.canvas do
        left = SIDE
        width = pdf.bounds.width - SIDE * 2
        baseline = TOP + 12
        pdf.stroke_color LINE
        pdf.line_width 0.75
        pdf.stroke_line [ left, baseline + 12 ], [ left + width, baseline + 12 ]
        pdf.fill_color BODY
        pdf.text_box winansi("Reel, photos, and coming dates: #{@address}"), at: [ left, baseline + 2 ], width: width - 110, height: 16, size: SIZE, overflow: :shrink_to_fit
        pdf.text_box @today.strftime("%B %Y"), at: [ left + width - 110, baseline + 2 ], width: 110, height: 16, size: SIZE, align: :right
        pdf.fill_color INK
      end
    end
  end
end
