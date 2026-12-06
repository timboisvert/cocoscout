# frozen_string_literal: true

namespace :contractors do
  desc "Move existing contractors into organizations of their own. Dry run by default; pass [apply] to do it. HOLD_BACK=12,34 skips those contractor ids. NAMES='12=Dan Feltey Productions;34=Quinn James Productions' names those contractors' organizations."
  task :move_to_organizations, [ :mode ] => :environment do |_t, args|
    apply = args[:mode] == "apply"
    hold_back = ENV["HOLD_BACK"].to_s.split(",").map(&:to_i)
    # contractor id => the name of the organization made for them, where it
    # isn't the contractor record's.
    names = ENV["NAMES"].to_s.split(";").filter_map { |pair| pair.split("=", 2) }.select { |id, name| id.to_i.positive? && name.present? }
                        .to_h { |id, name| [ id.to_i, name.strip ] }
    words = { makes: "Makes an organization", joins: "Joins the organization made for them", lands: "Connects to the organization they run",
              chooses: "They choose which organization at their next sign-in",
              connected: "Already connected", waits: "Waits: no sign-in yet" }

    puts apply ? "APPLYING. Organizations will be made and contracts connected. Nobody is notified." : "DRY RUN: nothing will be written. Re-run as contractors:move_to_organizations[apply] to do it."
    puts

    result = apply ? ContractorMove.run!(hold_back: hold_back, names: names) : nil
    rows = result ? result.rows : ContractorMove.plan(names: names)
    rows.each do |row|
      held = hold_back.include?(row.contract.contractor_id) ? " [HELD BACK]" : ""
      puts "#{row.contractor_name} (contractor #{row.contract.contractor_id}, contract #{row.contract.id}, #{row.contract.organization.name})#{held}"
      puts "  runs today:   #{row.runs.any? ? row.runs.join(', ') : 'no organization'}"
      puts "  the pass:     #{words[row.outcome]}#{" (#{row.organization_name})" if row.organization_name}"
      puts "  production:   #{row.production_name} · #{row.dates_ahead} #{'date'.pluralize(row.dates_ahead)} ahead"
      puts "  goes into:    #{row.lines_up}" if row.lines_up
      puts "  people added: #{row.people}" if row.people.positive?
      puts
    end

    puts "=" * 60
    names.each do |id, name|
      used = rows.any? { |row| row.contract.contractor_id == id && row.outcome == :makes && row.organization_name == name }
      puts "NAMES: contractor #{id} => #{name}#{used ? '' : ' (NOT USED: no organization is made for that contractor)'}"
    end
    rows.group_by(&:outcome).each { |outcome, group| puts "#{words[outcome]}: #{group.size} #{'contract'.pluralize(group.size)}" }
    if result
      puts
      puts "Organizations made: #{result.organizations_made}"
      puts "Contracts connected: #{result.contracts_connected}"
      puts "Viewers added: #{result.viewers_added}"
      result.failures.each { |failure| puts "FAILED: #{failure}" }
    end
  end
end
