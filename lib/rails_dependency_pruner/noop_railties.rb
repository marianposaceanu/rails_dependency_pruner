# frozen_string_literal: true

module RailsDependencyPruner
  module NoopRailties
    # Rails' app generator offers independent opt-outs for these three engines.
    # A marker identifies an omission already made by the boot plan.
    CANDIDATES = {
      "actioncable" => ["action_cable/engine", :ActionCableRailtie, :channel_classes],
      "actionmailbox" => ["action_mailbox/engine", :ActionMailboxRailtie, :inbound_email_mailboxes],
      "actiontext" => ["action_text/engine", :ActionTextRailtie, :action_text_declarations],
    }.freeze

    module_function

    def reviewed_paths(coverage:, boot_plan:, usage:, applications:)
      review = coverage&.payload&.fetch("optional_railties", nil)
      reviewed = review.is_a?(Hash) && review["review_required"] == false
      if coverage&.version != 2 || !reviewed
        raise ArgumentError, "--noop-railties requires a reviewed optional_railties section in a version 2 coverage manifest"
      end
      frameworks = review["unused"]
      if !frameworks.is_a?(Array) || (frameworks - CANDIDATES.keys).any?
        raise ArgumentError, "optional_railties.unused must list members of #{CANDIDATES.keys.join(', ')}"
      end
      return [] if frameworks.empty?

      require_relative "boot_prune_planner"
      require_relative "runtime_framework_matcher"
      runtime = RuntimeFrameworkMatcher.new(applications: applications)
      static = usage.feature_matches + usage.config_matches + usage.route_matches
      frameworks.uniq.sort.map do |framework|
        path, _, declarations = CANDIDATES.fetch(framework)
        omitted = Array(boot_plan["pruned_frameworks"]).include?(framework) && Array(boot_plan["pruned_railties"]).include?(path)
        if !omitted || Array(boot_plan["required_frameworks"]).include?(framework)
          raise ArgumentError, "Cannot generate a no-op for #{framework} because the boot plan has not omitted it"
        end
        catalog_use = static.any? { |match| match["framework"] == framework }
        if catalog_use || source_uses_engine?(usage, framework, path)
          raise ArgumentError, "Cannot generate a no-op for #{framework} because the app has matching source or configuration"
        end
        if coverage.public_send(declarations).any? || runtime.matches([framework]).any?
          raise ArgumentError, "Cannot generate a no-op for #{framework} because the workload or runtime uses it"
        end

        path
      end.sort
    end

    def source_uses_engine?(usage, framework, path)
      namespace = path.split("/").first
      constants = RuntimeFrameworkMatcher::CONSTANT_PREFIXES.fetch(framework)
      return true if usage.references.any? { |ref| ref.name.split("::").intersect?(constants) }

      directories = BootPrunePlanner::FRAMEWORK_APP_PATHS.fetch(framework, [])
      return true if directories.any? { |directory| usage.app_root.glob("#{directory}/**/*.rb").any? }

      usage.require_references.any? do |reference|
        target = reference.target.delete_suffix(".rb")
        declarative = reference.kind.to_s == "require" && reference.path == "config/application.rb" && target == path
        !declarative && (target == namespace || target.start_with?("#{namespace}/"))
      end
    end

    def validate_modes!(paths, settings)
      other_paths = Array(settings["skip_railties"]) + Array(settings["lazy_require_paths"])
      other_paths.each do |path|
        normalized = path.to_s.delete_prefix("./").delete_suffix(".rb")
        if paths.any? { |feature| normalized == feature || normalized.end_with?("/#{feature}") }
          raise ArgumentError, "A reviewed no-op railtie cannot also be forcibly skipped or deferred: #{path}"
        end
      end
    end

    def install!(feature)
      entry = CANDIDATES.each_value.find { |path, _, _| path == feature }
      raise ArgumentError, "Unknown no-op railtie #{feature}" unless entry

      _, name, = entry
      return if const_defined?(name, false)

      if $LOADED_FEATURES.any? { |path| path.end_with?("/#{feature}.rb") }
        raise ArgumentError, "The real #{feature} is already loaded"
      end
      const_set(name, Class.new(::Rails::Railtie))
    end
  end
end
