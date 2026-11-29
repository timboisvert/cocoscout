# frozen_string_literal: true

# Tips pulled onto a payout run from Settle up were kept day by day as text
# with no year ("Nov 14"). Pay People's date box couldn't show that, and the
# pages that read a run's days back guess the year, which goes wrong after
# New Year. Every such day gets its real date, on paid runs too (Tim,
# 2026-11-28: "I need the records fixed"): from the Settle up day its share
# is still tied to, or else the latest such day on or before the line was
# written. A day the worksheet had lost altogether comes back from the tied
# share of the same amount. Amounts, lines, and runs are not touched.
class DateTipsDaysOnPayoutRuns < ActiveRecord::Migration[8.1]
  TEXT = /\A[A-Z][a-z]{2} \d{1,2}\z/

  def up
    tied = Hash.new { |hash, key| hash[key] = [] }
    select_rows(<<~SQL).each { |line, date, amount, paid| tied[line.to_i] << [ Date.parse(date.to_s), amount.to_i - paid.to_i ] }
      SELECT tip_shares.payout_contribution_id, settlement_days.date, tip_shares.amount_cents, COALESCE(tip_shares.paid_cents, 0)
      FROM tip_shares JOIN settlement_days ON settlement_days.id = tip_shares.settlement_day_id
      WHERE tip_shares.payout_contribution_id IS NOT NULL
    SQL

    lines = days = 0
    select_rows("SELECT id, worksheet, created_at FROM payout_contributions WHERE worksheet IS NOT NULL").each do |id, raw, created_at|
      entries = raw.is_a?(String) ? JSON.parse(raw) : raw
      next unless entries.is_a?(Array)

      shares = tied[id.to_i]
      near = Time.zone.parse(created_at.to_s).to_date
      changed = 0
      entries.each do |entry|
        next unless entry.is_a?(Hash) && entry["date"].to_s.strip.match?(TEXT)

        text = entry["date"].to_s.strip
        share = shares.find { |date, _| date.strftime("%b %-d") == text }
        date = share ? share.first : latest(text, near)
        next unless date

        entry["date"] = date.iso8601
        changed += 1
      end
      entries.each do |entry|
        next unless entry.is_a?(Hash) && entry["date"].to_s.strip.empty?

        taken = entries.map { |other| other["date"].to_s }
        share = shares.find { |date, owed| taken.exclude?(date.iso8601) && owed == entry["amount_cents"].to_i }
        next unless share

        entry["date"] = share.first.iso8601
        changed += 1
      end
      next if changed.zero?

      execute("UPDATE payout_contributions SET worksheet = #{connection.quote(JSON.generate(entries))}::jsonb WHERE id = #{id.to_i}")
      lines += 1
      days += changed
    end
    say "Dated #{days} tips #{days == 1 ? 'day' : 'days'} on #{lines} payout run #{lines == 1 ? 'line' : 'lines'}"
  end

  # The dates are right either way; there is nothing to take back.
  def down; end

  private

  def latest(text, near)
    [ near.year, near.year - 1 ].each do |year|
      date = Date.strptime("#{text} #{year}", "%b %d %Y") rescue next
      return date if date <= near + 1
    end
    nil
  end
end
