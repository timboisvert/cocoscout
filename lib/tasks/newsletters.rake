# frozen_string_literal: true

namespace :newsletters do
  desc "The pass for today's contracts: each contractor's mailing list and ticket page (NewslettersPass). Dry run by default; pass [apply] to do it."
  task :pass, [ :mode ] => :environment do |_t, args|
    apply = args[:mode] == "apply"
    puts apply ? "APPLYING. Lists and ticket pages will be made, and each contractor's organization gets one notification." : "DRY RUN: nothing will be written. Re-run as newsletters:pass[apply] to do it."
    puts

    result = apply ? NewslettersPass.run! : nil
    rows = result ? result.rows : NewslettersPass.plan
    rows.each do |row|
      puts "#{row.contractor_name} at #{row.seller.name} (contract #{row.contract.id}, #{row.contract.production.name})"
      puts "  their organization: #{row.theirs ? row.theirs.name : 'none connected'}"
      puts "  the list:           #{row.list_words}"
      puts "  the box:            #{row.box_words}"
      puts "  the ticket page:    #{row.page_words}"
      puts "  left alone:         #{row.left_alone}" if row.left_alone
      puts
    end

    puts "=" * 60
    puts "#{rows.size} live #{'contract'.pluralize(rows.size)}; #{rows.count(&:left_alone)} make no list."
    puts "Past buyers are never added to a list."
    if result
      puts
      puts "Lists made: #{result.lists_made}"
      puts "Ticket pages made: #{result.pages_made}"
      puts "Followers kept for contractors' own organizations: #{result.followers_kept}"
      puts "People notified: #{result.notified}"
      result.failures.each { |failure| puts "FAILED: #{failure}" }
    end
  end
end
