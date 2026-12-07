# frozen_string_literal: true

require "csv"

# A spreadsheet of followers (newsletters plan, step 8): a CSV or
# tab-separated file, read into rows, with a guess at which column is the
# email address and which the name. What it finds becomes the same entries a
# paste makes (FollowerIntake), so the same check and the same rules follow:
# someone who unsubscribed or bounced is never put back, and everyone added
# counts as added by hand, by the person who uploaded the file.
#
# The file is kept between the steps as a blob, named in each form by its
# signed id, and removed once its people are added.
class FollowerUpload
  class Error < StandardError; end

  MAX_BYTES = 5.megabytes
  MAX_ROWS = 20_000
  # More new people than this are added in the background (FollowerUploadJob).
  BACKGROUND_OVER = 300
  KEPT_FOR = 6.hours
  # On the kept file, so one left behind can be found and removed.
  MARK = "follower_upload"
  EXCEL = "That is an Excel file. In Excel, choose File, then Save As, pick CSV, and upload the file it makes."

  # Which column holds what, by its place in the file (0 is the first).
  Columns = Struct.new(:email, :name, :first_name, :last_name, keyword_init: true) do
    def self.from(params)
      number = ->(value) { value.to_s.match?(/\A\d{1,3}\z/) ? value.to_i : nil }
      new(email: number.(params[:email]), name: number.(params[:name]), first_name: number.(params[:first_name]), last_name: number.(params[:last_name]))
    end
  end

  attr_reader :headers, :rows

  class << self
    # Keeps an uploaded file for the next steps; answers its signed id.
    def keep!(file, list)
      raise Error, "Choose a file to upload." unless file.respond_to?(:read) && file.respond_to?(:original_filename)
      raise Error, "Use a file under 5 MB. A larger list can be split into two files." if file.size > MAX_BYTES

      data = file.read
      new(data, filename: file.original_filename) # refuses what can't be read, before anything is kept
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(data), filename: file.original_filename.to_s.first(120), content_type: "text/csv", identify: false,
                                                     metadata: { MARK => true })
      blob.signed_id(purpose: purpose(list), expires_in: KEPT_FOR)
    end

    # The kept file, or nil when it is gone or isn't this list's.
    def blob_for(signed_id, list)
      signed_id.present? ? ActiveStorage::Blob.find_signed(signed_id.to_s, purpose: purpose(list)) : nil
    end

    def read(blob) = new(blob.download, filename: blob.filename.to_s)

    def purpose(list) = "follower-upload-#{list.id}"

    # Files someone uploaded and then walked away from: they hold people's
    # addresses, so they are removed a day later (FollowerUploadCleanupJob).
    def purge_abandoned!(before: 1.day.ago)
      ActiveStorage::Blob.unattached.where(active_storage_blobs: { created_at: ...before })
                         .where("active_storage_blobs.metadata LIKE ?", "%\"#{MARK}\":true%")
                         .find_each(&:purge).then { nil }
    end
  end

  def initialize(data, filename: "")
    data = data.to_s
    raise Error, EXCEL if filename.to_s.match?(/\.xlsx?\z/i) || data.start_with?("PK\u0003\u0004".b) || data.start_with?("\xD0\xCF\x11\xE0".b)
    raise Error, "Use a file under 5 MB. A larger list can be split into two files." if data.bytesize > MAX_BYTES

    table = parse(text_of(data), filename)
    raise Error, "That file has nothing in it." if table.empty?

    width = table.map(&:size).max
    table = table.map { |row| row + [ nil ] * (width - row.size) }
    @has_header = table.first.none? { |cell| cell.to_s.match?(FollowerIntake::EMAIL) }
    @headers = @has_header ? table.first.each_with_index.map { |cell, index| cell.to_s.squish.presence || letter(index) } : (0...width).map { |index| letter(index) }
    @rows = @has_header ? table.drop(1) : table
    raise Error, "That file has a heading row and nobody under it." if @rows.empty?
    raise Error, "That file has more than #{ActiveSupport::NumberHelper.number_to_delimited(MAX_ROWS)} rows. Split it into smaller files and upload each." if @rows.size > MAX_ROWS
  end

  def header? = @has_header

  # The first guess at which column is which, from the headings, and for the
  # email address from what the cells hold.
  def guess
    find = ->(pattern) { header? ? headers.index { |heading| heading.match?(pattern) } : nil }
    sample = rows.first(50)
    holds = ->(index) { sample.count { |row| row[index].to_s.match?(FollowerIntake::EMAIL) } }
    by_cells = (0...headers.size).max_by(&holds)
    by_cells = nil if by_cells && holds.(by_cells).zero?
    email = find.(/e-?mail/i) || by_cells
    first = find.(/\b(first|given)\b|\Afname\z/i)
    last = find.(/\b(last|sur|family)\s*name\b|\Asurname\z|\Alname\z|\Alast\z/i)
    name = find.(/\A(full\s*)?name\z|\Acontact\z|\Acustomer\z/i)
    name ||= (headers.size == 2 && !header? ? ([ 0, 1 ] - [ email ]).first : nil) unless first || last
    Columns.new(email: email, name: name, first_name: (first unless name), last_name: (last unless name))
  end

  # The file's people as a paste's entries: one per address, a row whose
  # email cell isn't an address marked so, and empty rows left out.
  def entries(columns)
    raise Error, "Choose the column that holds the email addresses." unless columns.email && columns.email < headers.size

    seen = Set.new
    rows.filter_map do |row|
      cell = row[columns.email].to_s.strip
      name = name_from(row, columns)
      next if cell.blank? && name.blank?

      email = cell[FollowerIntake::EMAIL]&.downcase
      next FollowerIntake::Entry.new(name: name, email: cell.first(80).presence || "(no email address)", status: "invalid") unless email
      next if seen.include?(email)

      seen << email
      FollowerIntake::Entry.new(name: name, email: email, status: nil)
    end
  end

  private

  def name_from(row, columns)
    cell = ->(index) { index && index < row.size ? row[index].to_s.squish : "" }
    name = columns.name ? cell.(columns.name) : [ cell.(columns.first_name), cell.(columns.last_name) ].compact_blank.join(" ")
    name.first(120).presence
  end

  # A file from Excel on Windows is often not UTF-8.
  def text_of(data)
    text = data.dup.force_encoding(Encoding::UTF_8).delete_prefix("﻿")
    return text if text.valid_encoding?

    data.dup.force_encoding(Encoding::WINDOWS_1252).encode(Encoding::UTF_8, invalid: :replace, undef: :replace, replace: "")
  end

  def parse(text, filename)
    first_line = text.each_line.first.to_s
    separator = if filename.to_s.match?(/\.(tsv|tab)\z/i) || first_line.count("\t") > first_line.count(",") then "\t"
    elsif first_line.count(";") > first_line.count(",") then ";"
    else ","
    end
    CSV.parse(text, col_sep: separator, liberal_parsing: true, skip_blanks: true)
       .map { |row| row.map { |cell| cell.to_s.strip.presence } }
       .reject { |row| row.all?(&:nil?) }
  rescue CSV::MalformedCSVError
    raise Error, "We couldn't read that file. Save it as a CSV and upload it again."
  end

  # "Column A", "Column B", for a file with no heading row.
  def letter(index)
    "Column #{index < 26 ? ('A'.ord + index).chr : "#{('A'.ord + (index / 26) - 1).chr}#{('A'.ord + (index % 26)).chr}"}"
  end
end
