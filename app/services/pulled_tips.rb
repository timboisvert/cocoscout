# frozen_string_literal: true

# The tips on a Pay People line that were pulled in from settled days
# (Settle up), in the shape the page posts and its saved draft keeps:
#
#   "tips" => "259.44", "tips_sheet" => ["2026-11-18|26.22", ...],
#   "cash_tips" => "", "cash_tips_sheet" => [...], "tip_share_ids" => ["19", ...]
#
# Two things went wrong with them (Tim, 2026-11-28):
#
#   - A pulled day was kept as "Nov 18", text with no year. The worksheet's
#     date box only takes a real date, so it showed the amount with no date,
#     and saving the worksheet then dropped the day for good.
#   - A draft saved a moment after its run was added put the lines just paid
#     back into the draft, days and share ids included. Adding that draft to
#     a run would have paid those days a second time: the shares were no
#     longer waiting, so nothing tied the money to them or stopped it.
#
# clean answers the lines with every day a real date, and without the days
# whose share is no longer waiting. Pay People reads its draft through it and
# posts through it, so a day already on a run can't ride a second one.
module PulledTips
  ISO = /\A\d{4}-\d{2}-\d{2}\z/
  TEXT = /\A[A-Z][a-z]{2} \d{1,2}\z/
  # method => [the line's total, its day-by-day sheet]
  FIELDS = { "payout" => %w[tips tips_sheet], "cash" => %w[cash_tips cash_tips_sheet] }.freeze

  LeftOff = Data.define(:member_id, :date, :amount_cents)

  module_function

  # [lines, left_off]: the lines cleaned, and each day taken off them.
  def clean(lines, organization)
    return [ lines, [] ] unless lines.respond_to?(:each_pair)

    lines = lines.deep_dup
    ids = lines.values.flat_map { |line| line.respond_to?(:key?) ? Array(line["tip_share_ids"]) : [] }.map(&:to_i).reject(&:zero?)
    shares = ids.empty? ? {} : TipShare.joins(:settlement_day).where(settlement_days: { organization_id: organization.id }, id: ids)
                                       .includes(:settlement_day).index_by(&:id)
    waiting = shares.empty? ? [] : TipShare.waiting_for(organization).where(id: shares.keys).pluck("tip_shares.id")
    people = shares.empty? ? {} : organization.organization_staff_members.where(id: lines.keys).pluck(:id, :person_id).to_h
    left_off = []

    lines.each_pair do |member_id, line|
      next unless line.respond_to?(:key?)

      sheets = FIELDS.transform_values { |(_, sheet)| line.key?(sheet) ? entries(line[sheet]) : nil }
      mine = Array(line["tip_share_ids"]).filter_map { |id| shares[id.to_i] }.select { |share| share.person_id == people[member_id.to_i] }

      # A day the worksheet lost (saved while it showed no date) comes back
      # from the share of the same amount.
      sheets.each do |method, sheet|
        next unless sheet

        undated = mine.select { |share| share.method == method && sheet.none? { |day, _| day == share.day_iso } }
        sheet.each do |entry|
          next if entry[0].present?

          share = undated.find { |s| cents(entry[1]) == s.owed_cents } or next
          undated.delete(share)
          entry[0] = share.day_iso
        end
      end

      # A share that is no longer waiting is already on a run, was paid
      # before, or its day is open again in Settle up: its day comes off.
      mine.reject { |share| waiting.include?(share.id) }.each do |share|
        total, = FIELDS.fetch(share.method)
        sheet = sheets[share.method] or next
        # By its day; or, if someone changed the date in the worksheet, by
        # what the share put there.
        at = sheet.index { |day, _| day == share.day_iso } || sheet.index { |_, amount| cents(amount) == share.owed_cents } or next

        amount = cents(sheet.delete_at(at)[1])
        left = [ cents(line[total]) - amount, 0 ].max
        line[total] = left.zero? ? "" : format("%.2f", left / 100.0)
        left_off << LeftOff.new(member_id: member_id.to_i, date: share.settlement_day.date, amount_cents: amount)
      end

      sheets.each { |method, sheet| line[FIELDS.fetch(method).last] = sheet.map { |day, amount| "#{day}|#{amount}" } if sheet }
      line["tip_share_ids"] = mine.select { |share| waiting.include?(share.id) }.map { |share| share.id.to_s } if line.key?("tip_share_ids")
    end

    [ lines, left_off ]
  end

  # "Nov 18" as a real date: the latest Nov 18 on or before the day it was
  # written. Anything else is answered as it came.
  def day(value, near: Date.current)
    text = value.to_s.strip
    return text unless text.match?(TEXT)

    [ near.year, near.year - 1 ].each do |year|
      date = Date.strptime("#{text} #{year}", "%b %d %Y") rescue next
      return date.iso8601 if date <= near + 1
    end
    text
  end

  def entries(raw)
    Array(raw).map do |entry|
      date, amount = entry.to_s.split("|", 2)
      [ day(date), amount.to_s ]
    end
  end

  def cents(value)
    (value.to_s.delete("$,").to_d * 100).round
  rescue ArgumentError
    0
  end
end
