# frozen_string_literal: true

require "csv"

module Sales
  # A CSV or Excel file's first sheet, as [headings, rows].
  module SheetReader
    class Unreadable < StandardError; end
    MOST_ROWS = 5_000
    MOST_BYTES = 10.megabytes
    MOST_UNPACKED = 60.megabytes

    module_function

    def read(filename, bytes)
      raise Unreadable, "Choose a sheet under 10 MB." if bytes.bytesize > MOST_BYTES

      rows = filename.to_s.downcase.end_with?(".xlsx") ? excel(bytes) : csv(bytes)
      rows = rows.map { |row| row.map { |cell| cell.to_s.strip } }.reject { |row| row.all?(&:blank?) }
      raise Unreadable, "That sheet is empty. Its first row should be the headings." if rows.size < 2
      raise Unreadable, "Add a sheet of #{MOST_ROWS.to_fs(:delimited)} rows or fewer." if rows.size > MOST_ROWS + 1

      headings = rows.first.each_with_index.map { |heading, i| heading.presence || "Column #{i + 1}" }
      headings = headings.each_with_index.map { |heading, i| headings.index(heading) == i ? heading : "#{heading} (#{i + 1})" }
      [ headings, rows.drop(1).map { |row| Array.new(headings.size) { |i| row[i].to_s } } ]
    end

    def csv(bytes)
      text = bytes.dup.force_encoding("UTF-8")
      text = bytes.dup.force_encoding("Windows-1252").encode("UTF-8", invalid: :replace, undef: :replace) unless text.valid_encoding?
      CSV.parse(text.delete_prefix("﻿"), liberal_parsing: true)
    rescue CSV::MalformedCSVError
      raise Unreadable, "That file couldn't be read. Save the sheet as CSV or Excel (.xlsx) and add it again."
    end

    def excel(bytes)
      zip = Zip::File.open_buffer(StringIO.new(bytes))
      raise Unreadable, "Choose a smaller sheet." if zip.sum { |entry| entry.size.to_i } > MOST_UNPACKED

      shared = xml(zip, "xl/sharedStrings.xml")&.css("si")&.map { |item| item.css("t").map(&:text).join } || []
      sheet = zip.glob("xl/worksheets/*.xml").min_by { |entry| entry.name[/\d+/].to_i } || raise(Unreadable, "That file has no sheet in it.")
      xml(zip, sheet.name).css("sheetData row").map { |row| cells(row, shared) }
    rescue Zip::Error
      raise Unreadable, "That file couldn't be read. Save the sheet as CSV or Excel (.xlsx) and add it again."
    end

    def xml(zip, name) = zip.find_entry(name)&.then { |entry| Nokogiri::XML(entry.get_input_stream.read).remove_namespaces! }

    def cells(row, shared)
      row.css("c").each_with_object([]) do |cell, values|
        column = cell["r"].to_s[/\A[A-Z]+/].to_s.each_char.reduce(0) { |sum, letter| (sum * 26) + letter.ord - 64 } - 1
        values[column.clamp(0, 500)] = case cell["t"]
        when "s" then shared[cell.at_css("v")&.text.to_i]
        when "inlineStr" then cell.css("t").map(&:text).join
        else cell.at_css("v")&.text.to_s
        end
      end
    end
  end
end
