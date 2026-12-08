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

  desc "Moves every contractor's mailing list into the contractor's own organization (NewslettersListsMove). Dry run by default; pass [apply] to do it."
  task :move_lists, [ :mode ] => :environment do |_t, args|
    apply = args[:mode] == "apply"
    puts apply ? "APPLYING. Copies are folded into each contractor's main list. Nobody is deleted and nobody is notified." : "DRY RUN: nothing will be written. Re-run as newsletters:move_lists[apply] to do it."
    puts

    result = apply ? NewslettersListsMove.run! : nil
    boxes = result ? result.boxes : NewslettersListsMove.box_rows
    copies = result ? result.copies : NewslettersListsMove.copy_rows

    puts "THE BOXES AT SELLERS' CHECKOUTS (#{boxes.size})"
    boxes.each do |row|
      puts "#{row.contractor_name} at #{row.seller.name} (list #{row.list.id})"
      puts "  their organization:  #{row.theirs ? row.theirs.name : 'none connected; the box keeps its people until one is'}"
      puts "  ticked the box:      #{row.joined}"
      puts "  ticked only this:    #{row.only_this_box} (#{row.seller.name} no longer counts or emails them)"
      puts "  was kept unshared:   yes, shared with the contractor from now on" if row.was_unshared
      row.unsent_emails.each { |email| puts "  EMAIL STILL TO GO:   \"#{email.subject.presence || 'Untitled'}\" (#{email.status}, id #{email.id}) names this box, and can no longer be sent to it" }
      puts
    end

    puts "THE COPIES IN CONTRACTORS' ORGANIZATIONS (#{copies.size})"
    copies.each do |row|
      words = { removed: "its people join the main list, and the copy is removed",
                archived: "its people join the main list, and the copy is archived so #{row.sent_emails.size} sent #{'email'.pluralize(row.sent_emails.size)} keep its name",
                kept_as_a_list: "its people join the main list, and the copy stays as an ordinary list because #{row.unsent_emails.size} #{'email'.pluralize(row.unsent_emails.size)} still to go name it" }
      puts "#{row.list.name} in #{row.organization.name} (list #{row.list.id}), from #{row.seller&.name || 'a seller that is gone'}"
      puts "  people on it: #{row.people}"
      puts "  what happens: #{words.fetch(row.outcome)}"
      puts
    end

    puts "=" * 60
    puts "#{boxes.size} #{'box'.pluralize(boxes.size)}; #{boxes.sum(&:only_this_box)} people ticked only a contractor's box."
    puts "#{copies.size} #{'copy'.pluralize(copies.size)} to fold in."
    if result
      puts
      puts "Boxes shared with their contractor for the first time: #{result.shared_now}"
      puts "People put on a contractor's main list from a copy: #{result.joined_main}"
      puts "Copies removed: #{result.removed}; archived: #{result.archived}; kept as ordinary lists: #{result.kept}"
      puts "People newly fed to contractors' organizations: #{result.fed}"
    end
  end
end
