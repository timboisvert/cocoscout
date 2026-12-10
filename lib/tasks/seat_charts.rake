# frozen_string_literal: true

# One line for each seat chart: a hash over every seat's id, row, number,
# label, place, kind, whether it is for sale, and its rank. Run it before
# and after a change that must move no seat (the designer's migration, a
# release), and compare the two outputs: they must be the same.
#
#   bin/rails seat_charts:fingerprint > before.txt
#   bin/rails db:migrate
#   bin/rails seat_charts:fingerprint > after.txt
#   diff before.txt after.txt
namespace :seat_charts do
  desc "Print a hash of every seat's place and numbers, one line for each chart"
  task fingerprint: :environment do
    all = Digest::SHA256.new
    SeatChart.order(:id).find_each do |chart|
      digest = Digest::SHA256.new
      Seat.joins(:seat_section).where(seat_sections: { seat_chart_id: chart.id }).order(:id)
          .pluck(:id, :seat_section_id, :row_label, :number, :label, :x, :y, :kind, :killed, :best_rank).each do |id, section_id, row, number, label, x, y, kind, killed, rank|
        digest << [ id, section_id, row, number, label, format("%.3f", x), format("%.3f", y), kind, killed, rank ].join("|") << "\n"
      end
      all << digest.hexdigest
      puts "#{chart.id}\t#{digest.hexdigest[0, 16]}\t#{chart.name}"
    end
    puts "all\t#{all.hexdigest[0, 16]}"
  end
end
