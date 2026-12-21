# frozen_string_literal: true

namespace :routes do
  desc "Validate that all URL/path helpers used in views exist as actual routes"
  task validate_helpers: :environment do
    require "set"

    # Load all routes to get valid helper names
    Rails.application.reload_routes!
    valid_helpers = Set.new

    Rails.application.routes.routes.each do |route|
      name = route.name
      next unless name.present?

      valid_helpers << "#{name}_path"
      valid_helpers << "#{name}_url"
    end

    # Also add rails built-in helpers
    valid_helpers << "rails_blob_path"
    valid_helpers << "rails_blob_url"
    valid_helpers << "rails_storage_redirect_path"
    valid_helpers << "rails_storage_redirect_url"
    valid_helpers << "rails_storage_proxy_path"
    valid_helpers << "rails_storage_proxy_url"
    valid_helpers << "rails_representation_path"
    valid_helpers << "rails_representation_url"
    valid_helpers << "polymorphic_path"
    valid_helpers << "polymorphic_url"

    # Pattern to match URL/path helper calls in ERB files
    # Matches: helper_name( or helper_name(@ or helper_name(@var, etc.
    helper_pattern = /\b([a-z_]+(?:_path|_url))\s*\(/

    errors = []
    view_files = Dir.glob(Rails.root.join("app/views/**/*.erb"))

    view_files.each do |file|
      content = File.read(file)
      line_number = 0

      content.each_line do |line|
        line_number += 1
        line.scan(helper_pattern) do |match|
          helper_name = match[0]

          # Skip dynamic/interpolated helpers and common non-route helpers
          next if helper_name.start_with?("safe_")
          next if %w[image_path asset_path font_path].include?(helper_name)
          # View/SVG helper methods that end in _path but are NOT route helpers:
          #   icon_path / nav_icon_path -> return an SVG path `d` string
          #   payout_contribution_source_path -> returns a source object's path
          next if %w[icon_path nav_icon_path payout_contribution_source_path].include?(helper_name)
          # Ticketing: TicketingHelper#ticket_production_path/_url build a
          # production's ticket page address from its public key (they call the
          # real tickets_event_* helpers); ShortLink#short_path is a model
          # method ("/t/CODE"); code_url is a partial's local.
          next if %w[ticket_production_path ticket_production_url short_path code_url].include?(helper_name)
          # Home (V1.1): HomeHelper#home_day_path / #home_week_path build
          # manage_path with the day or week (and the 3/7-day choice) set.
          next if %w[home_day_path home_week_path].include?(helper_name)
          # Public forms (1.5.3): PublicFormsHelper#public_form_directions_url
          # is a map link for a location, and #public_form_more_path the
          # organization's page to go on to; more_path is a partial's local.
          next if %w[public_form_directions_url public_form_more_path more_path].include?(helper_name)
          # A production's page: ProductionPageHelper#production_page_needs_path
          # picks the real route a Needs doing line goes to (a vacancy, the
          # auditions, a show change).
          next if helper_name == "production_page_needs_path"
          # An organization's ticket page: TicketingHelper#box_office_listing_path
          # / #box_office_production_path open the organization's own page for
          # a date, or the selling organization's for one under contract (they
          # call the real tickets_event_path).
          next if %w[box_office_listing_path box_office_production_path].include?(helper_name)
          # Newsletters: NewsletterTemplatesHelper#newsletter_template_use_path
          # picks the real route that starts an email from a template (one of
          # the organization's own, or a built-in one);
          # FollowerEmailClickMap.short_url is a service method that shortens
          # an address for a list of clicked links.
          next if %w[newsletter_template_use_path short_url].include?(helper_name)
          # My Profile: ProfileEditorHelper#profile_editor_path picks the real
          # route for a section of the default profile or of a second one;
          # PublicProfilesHelper#profile_resume_download_path picks the one for
          # the résumé someone uploaded or the one CocoScout makes.
          next if %w[profile_editor_path profile_resume_download_path].include?(helper_name)

          unless valid_helpers.include?(helper_name)
            relative_path = Pathname.new(file).relative_path_from(Rails.root)
            errors << {
              file: relative_path.to_s,
              line: line_number,
              helper: helper_name,
              context: line.strip[0..100]
            }
          end
        end
      end
    end

    if errors.empty?
      puts "\n✅ All #{view_files.size} view files have valid route helpers!\n\n"
    else
      puts "\n❌ Found #{errors.size} invalid route helper(s):\n\n"

      errors.each do |error|
        puts "  #{error[:file]}:#{error[:line]}"
        puts "    Helper: #{error[:helper]}"
        puts "    Context: #{error[:context]}"
        puts ""
      end

      # Suggest similar valid helpers
      errors.map { |e| e[:helper] }.uniq.each do |invalid_helper|
        similar = valid_helpers.select { |h| similar_helper?(h, invalid_helper) }.first(3)
        if similar.any?
          puts "  💡 Did you mean one of these for '#{invalid_helper}'?"
          similar.each { |s| puts "     - #{s}" }
          puts ""
        end
      end

      exit 1
    end
  end

  def similar_helper?(valid, invalid)
    # Simple similarity check - shares significant parts
    valid_parts = valid.gsub(/_path|_url/, "").split("_")
    invalid_parts = invalid.gsub(/_path|_url/, "").split("_")

    shared = valid_parts & invalid_parts
    shared.size >= [ valid_parts.size, invalid_parts.size ].min * 0.6
  end
end
