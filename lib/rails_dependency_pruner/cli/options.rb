# frozen_string_literal: true

require "optparse"
require "pathname"

module RailsDependencyPruner
  class CLI
    class Options
      attr_reader :argv

      def initialize(argv)
        @argv = argv
      end

      def audit(require_app:)
        options = {
          app_root: nil,
          rails_root: nil,
          scan_roots: AppUsage::DEFAULT_SCAN_ROOTS,
          frameworks: ConstantIndex::DEFAULT_FRAMEWORKS,
          include_tree: true,
          include_unused: true,
          json: false,
          write_shim: nil,
          write_profile: nil,
          deterministic: false,
          mode: "guard",
          coverage_path: nil,
          runtime_evidence_paths: [],
        }

        parser = OptionParser.new do |parser|
          parser.banner = "Usage: rails-dependency-pruner [index|audit] [options]"
          parser.on("--rails-root PATH", "Rails source checkout root for fixture/dev analysis") { |path| options[:rails_root] = path }
          parser.on("--app PATH", "Rails app root to scan") { |path| options[:app_root] = path }
          parser.on("--scan ROOTS", "Comma-separated app-relative roots to scan") { |roots| options[:scan_roots] = split_csv(roots) }
          parser.on("--frameworks NAMES", "Comma-separated Rails framework directories to scan") { |names| options[:frameworks] = split_csv(names) }
          parser.on("--[no-]tree", "Include dependency tree in JSON output") { |value| options[:include_tree] = value }
          parser.on("--[no-]unused", "Include full unused constants list in JSON output") { |value| options[:include_unused] = value }
          parser.on("--json", "Print JSON output") { options[:json] = true }
          parser.on("--runtime-evidence PATHS", "Comma-separated runtime evidence JSON files") { |paths| options[:runtime_evidence_paths] = split_csv(paths) }
          parser.on("--coverage PATH", "Coverage manifest used for deterministic profile context") { |path| options[:coverage_path] = path }
          parser.on("--write-profile PATH", "Write a Rails engine profile for unused constants") { |path| options[:write_profile] = path }
          parser.on("--deterministic", "Write schema 2 deterministic profile when used with --write-profile") { options[:deterministic] = true }
          parser.on("--mode MODE", "Profile mode for deterministic profiles") { |mode| options[:mode] = mode }
          parser.on("--write-shim PATH", "Write a fail-fast shim for unused constants") { |path| options[:write_shim] = path }
          parser.on("-h", "--help", "Print help") do
            puts parser
            exit 0
          end
        end

        parser.parse!(argv)

        options[:rails_root] ||= ENV["RAILS_ROOT_FOR_PRUNER"]
        raise ArgumentError, "--app is required for audit" if require_app && blank?(options[:app_root])

        options
      end

      def profile_validate(usage: "profile validate")
        options = {
          app_root: nil,
          rails_root: nil,
          scan_roots: AppUsage::DEFAULT_SCAN_ROOTS,
          frameworks: ConstantIndex::DEFAULT_FRAMEWORKS,
          profile_path: nil,
          coverage_path: nil,
          runtime_evidence_paths: [],
        }

        parser = OptionParser.new do |parser|
          parser.banner = "Usage: rails-dependency-pruner #{usage} [options]"
          parser.on("--profile PATH", "Profile to validate") { |path| options[:profile_path] = path }
          parser.on("--app PATH", "Rails app root") { |path| options[:app_root] = path }
          parser.on("--rails-root PATH", "Rails source checkout root for fixture/dev analysis") { |path| options[:rails_root] = path }
          parser.on("--scan ROOTS", "Comma-separated app-relative roots to scan") { |roots| options[:scan_roots] = split_csv(roots) }
          parser.on("--frameworks NAMES", "Comma-separated Rails framework directories to scan") { |names| options[:frameworks] = split_csv(names) }
          parser.on("--runtime-evidence PATHS", "Comma-separated runtime evidence JSON files") { |paths| options[:runtime_evidence_paths] = split_csv(paths) }
          parser.on("--coverage PATH", "Coverage manifest used for deterministic profile context") { |path| options[:coverage_path] = path }
          parser.on("-h", "--help", "Print help") do
            puts parser
            exit 0
          end
        end

        parser.parse!(argv)
        options[:rails_root] ||= ENV["RAILS_ROOT_FOR_PRUNER"]
        raise ArgumentError, "--profile is required" if blank?(options[:profile_path])
        raise ArgumentError, "--app is required" if blank?(options[:app_root])

        options
      end

      def profile_build(usage: "profile build")
        options = {
          app_root: nil,
          rails_root: nil,
          scan_roots: AppUsage::DEFAULT_SCAN_ROOTS,
          frameworks: ConstantIndex::DEFAULT_FRAMEWORKS,
          runtime_evidence_paths: [],
          coverage_path: nil,
          mode: "guard",
          disable_eager_load: false,
          skip_railties: [],
          lazy_require_paths: [],
          lazy_gems: [],
          write_path: nil,
          json: false,
        }

        parser = OptionParser.new do |parser|
          parser.banner = "Usage: rails-dependency-pruner #{usage} [options]"
          parser.on("--app PATH", "Rails app root") { |path| options[:app_root] = path }
          parser.on("--rails-root PATH", "Rails source checkout root for fixture/dev analysis") { |path| options[:rails_root] = path }
          parser.on("--scan ROOTS", "Comma-separated app-relative roots to scan") { |roots| options[:scan_roots] = split_csv(roots) }
          parser.on("--frameworks NAMES", "Comma-separated Rails framework directories to scan") { |names| options[:frameworks] = split_csv(names) }
          parser.on("--runtime-evidence PATHS", "Comma-separated runtime evidence JSON files") { |paths| options[:runtime_evidence_paths] = split_csv(paths) }
          parser.on("--coverage PATH", "Coverage manifest used for deterministic profile context") { |path| options[:coverage_path] = path }
          parser.on("--mode MODE", "Profile mode") { |mode| options[:mode] = mode }
          parser.on("--disable-eager-load", "Add an extreme boot setting to disable eager load") { options[:disable_eager_load] = true }
          parser.on("--warm-active-record", "Resolve retained ActiveRecord::Base at boot when eager loading is disabled") do
            options[:warm_active_record] = true
          end
          parser.on("--skip-railties PATHS", "Comma-separated railties to skip in extreme boot mode") { |paths| options[:skip_railties] = split_csv(paths) }
          parser.on("--lazy-requires PATHS", "Comma-separated require paths to defer in extreme boot mode") { |paths| options[:lazy_require_paths] = split_csv(paths) }
          parser.on("--lazy-gems NAMES", "Comma-separated gems to defer during Bundler.require") { |names| options[:lazy_gems] = split_csv(names) }
          parser.on("--write PATH", "Write deterministic profile") { |path| options[:write_path] = path }
          parser.on("--json", "Print JSON output") { options[:json] = true }
          parser.on("-h", "--help", "Print help") do
            puts parser
            exit 0
          end
        end

        parser.parse!(argv)
        options[:rails_root] ||= ENV["RAILS_ROOT_FOR_PRUNER"]
        raise ArgumentError, "--app is required" if blank?(options[:app_root])
        raise ArgumentError, "--write is required" if blank?(options[:write_path])

        options
      end

      def explain
        options = {
          app_root: nil,
          rails_root: nil,
          scan_roots: AppUsage::DEFAULT_SCAN_ROOTS,
          frameworks: ConstantIndex::DEFAULT_FRAMEWORKS,
          runtime_evidence_paths: [],
          profile_path: nil,
          json: false,
        }

        parser = OptionParser.new do |parser|
          parser.banner = "Usage: rails-dependency-pruner explain TARGET [options]"
          parser.on("--profile PATH", "Read explanation from an existing profile") { |path| options[:profile_path] = path }
          parser.on("--app PATH", "Rails app root to scan when --profile is not used") { |path| options[:app_root] = path }
          parser.on("--rails-root PATH", "Rails source checkout root for fixture/dev analysis") { |path| options[:rails_root] = path }
          parser.on("--scan ROOTS", "Comma-separated app-relative roots to scan") { |roots| options[:scan_roots] = split_csv(roots) }
          parser.on("--frameworks NAMES", "Comma-separated Rails framework directories to scan") { |names| options[:frameworks] = split_csv(names) }
          parser.on("--runtime-evidence PATHS", "Comma-separated runtime evidence JSON files") { |paths| options[:runtime_evidence_paths] = split_csv(paths) }
          parser.on("--json", "Print JSON output") { options[:json] = true }
          parser.on("-h", "--help", "Print help") do
            puts parser
            exit 0
          end
        end

        parser.parse!(argv)
        options[:rails_root] ||= ENV["RAILS_ROOT_FOR_PRUNER"]
        raise ArgumentError, "--app is required when --profile is not used" if blank?(options[:profile_path]) && blank?(options[:app_root])

        options
      end

      def plan
        options = {
          app_root: Dir.pwd,
          rails_root: nil,
          scan_roots: AppUsage::DEFAULT_SCAN_ROOTS,
          frameworks: ConstantIndex::DEFAULT_FRAMEWORKS,
          runtime_evidence_paths: [],
          coverage_path: nil,
          profile_path: nil,
          patch_path: nil,
          disable_eager_load: false,
          skip_railties: [],
          lazy_require_paths: [],
          lazy_gems: [],
          json: false,
        }

        parser = OptionParser.new do |parser|
          parser.banner = "Usage: rails-dependency-pruner plan [options]"
          parser.on("--app PATH", "Rails app root; defaults to current directory") { |path| options[:app_root] = path }
          parser.on("--profile PATH", "Write deterministic profile; defaults to config/rails_dependency_pruner_profile.json") { |path| options[:profile_path] = path }
          parser.on("--write PATH", "Alias for --profile") { |path| options[:profile_path] = path }
          parser.on("--patch PATH", "Write a reviewed boot-plan patch") { |path| options[:patch_path] = path }
          parser.on("--rails-root PATH", "Rails source checkout root for fixture/dev analysis") { |path| options[:rails_root] = path }
          parser.on("--scan ROOTS", "Comma-separated app-relative roots to scan") { |roots| options[:scan_roots] = split_csv(roots) }
          parser.on("--frameworks NAMES", "Comma-separated Rails framework directories to scan") { |names| options[:frameworks] = split_csv(names) }
          parser.on("--runtime-evidence PATHS", "Comma-separated runtime evidence JSON files") { |paths| options[:runtime_evidence_paths] = split_csv(paths) }
          parser.on("--coverage PATH", "Coverage manifest used for deterministic profile context") { |path| options[:coverage_path] = path }
          parser.on("--disable-eager-load", "Add an extreme boot setting to disable eager load") { options[:disable_eager_load] = true }
          parser.on("--warm-active-record", "Resolve retained ActiveRecord::Base at boot when eager loading is disabled") do
            options[:warm_active_record] = true
          end
          parser.on("--skip-railties PATHS", "Comma-separated railties to skip in extreme boot mode") { |paths| options[:skip_railties] = split_csv(paths) }
          parser.on("--lazy-requires PATHS", "Comma-separated require paths to defer in extreme boot mode") { |paths| options[:lazy_require_paths] = split_csv(paths) }
          parser.on("--lazy-gems NAMES", "Comma-separated gems to defer during Bundler.require") { |names| options[:lazy_gems] = split_csv(names) }
          parser.on("--json", "Print JSON output") { options[:json] = true }
          parser.on("-h", "--help", "Print help") do
            puts parser
            exit 0
          end
        end

        parser.parse!(argv)
        options[:rails_root] ||= ENV["RAILS_ROOT_FOR_PRUNER"]
        options[:app_root] = File.expand_path(options.fetch(:app_root))
        options[:profile_path] = app_relative_path(
          options.fetch(:app_root),
          options[:profile_path] || "config/rails_dependency_pruner_profile.json",
        )
        options[:patch_path] = app_relative_path(options.fetch(:app_root), options[:patch_path]) if options[:patch_path]

        options
      end

      def profile_diff(usage: "profile diff")
        options = {
          old_profile_path: nil,
          new_profile_path: nil,
          semantic: false,
          json: false,
        }

        parser = OptionParser.new do |parser|
          parser.banner = "Usage: rails-dependency-pruner #{usage} [options]"
          parser.on("--old PATH", "Previous profile") { |path| options[:old_profile_path] = path }
          parser.on("--new PATH", "New profile") { |path| options[:new_profile_path] = path }
          parser.on("--semantic", "Ignore derived profile id and approval-only changes") { options[:semantic] = true }
          parser.on("--json", "Print JSON output") { options[:json] = true }
          parser.on("-h", "--help", "Print help") do
            puts parser
            exit 0
          end
        end

        parser.parse!(argv)
        raise ArgumentError, "--old is required" if blank?(options[:old_profile_path])
        raise ArgumentError, "--new is required" if blank?(options[:new_profile_path])

        options
      end

      def verify(usage: "verify", default_production: false, default_approve_production: false)
        options = {
          app_root: nil,
          rails_root: nil,
          scan_roots: AppUsage::DEFAULT_SCAN_ROOTS,
          frameworks: ConstantIndex::DEFAULT_FRAMEWORKS,
          profile_path: nil,
          coverage_path: nil,
          measurement_path: nil,
          measurement_paths: [],
          runtime_evidence_paths: [],
          production: default_production,
          approve_production: default_approve_production,
          approved_by: ENV["RAILS_DEPENDENCY_PRUNER_APPROVED_BY"],
          json: false,
        }

        parser = OptionParser.new do |parser|
          parser.banner = "Usage: rails-dependency-pruner #{usage} [options]"
          parser.on("--profile PATH", "Profile to verify") { |path| options[:profile_path] = path }
          parser.on("--app PATH", "Rails app root") { |path| options[:app_root] = path }
          parser.on("--rails-root PATH", "Rails source checkout root for fixture/dev analysis") { |path| options[:rails_root] = path }
          parser.on("--scan ROOTS", "Comma-separated app-relative roots to scan") { |roots| options[:scan_roots] = split_csv(roots) }
          parser.on("--frameworks NAMES", "Comma-separated Rails framework directories to scan") { |names| options[:frameworks] = split_csv(names) }
          parser.on("--runtime-evidence PATHS", "Comma-separated runtime evidence JSON files") { |paths| options[:runtime_evidence_paths] = split_csv(paths) }
          parser.on("--coverage PATH", "Coverage manifest used for deterministic profile context") { |path| options[:coverage_path] = path }
          parser.on("--measurement PATH", "Measurement or ablation JSON used by production memory policy") { |path| options[:measurement_path] = path }
          parser.on("--measurements PATHS", "Comma-separated measurement JSON files for production suite checks") { |paths| options[:measurement_paths] = split_csv(paths) }
          parser.on("--production", "Require production verification gates") { options[:production] = true }
          parser.on("--approve-production", "Set safety.production_allowed=true after successful --production verify") { options[:approve_production] = true }
          parser.on("--approved-by NAME", "Reviewer recorded in safety.approved_by") { |name| options[:approved_by] = name }
          parser.on("--json", "Print JSON output") { options[:json] = true }
          parser.on("-h", "--help", "Print help") do
            puts parser
            exit 0
          end
        end

        parser.parse!(argv)
        options[:rails_root] ||= ENV["RAILS_ROOT_FOR_PRUNER"]
        raise ArgumentError, "--profile is required" if blank?(options[:profile_path])
        raise ArgumentError, "--app is required" if blank?(options[:app_root])
        raise ArgumentError, "use either --measurement or --measurements" if options[:measurement_path] && !options.fetch(:measurement_paths).empty?
        raise ArgumentError, "--measurement does not exist" if options[:measurement_path] && !File.exist?(options[:measurement_path])
        options.fetch(:measurement_paths).each do |path|
          raise ArgumentError, "--measurements entry does not exist: #{path}" unless File.exist?(path)
        end
        raise ArgumentError, "--approve-production requires --production" if options[:approve_production] && !options[:production]

        options
      end

      def doctor
        options = {
          app_root: nil,
          json: false,
        }

        parser = OptionParser.new do |parser|
          parser.banner = "Usage: rails-dependency-pruner doctor [options]"
          parser.on("--app PATH", "Rails app root") { |path| options[:app_root] = path }
          parser.on("--json", "Print JSON output") { options[:json] = true }
          parser.on("-h", "--help", "Print help") do
            puts parser
            exit 0
          end
        end

        parser.parse!(argv)
        raise ArgumentError, "--app is required" if blank?(options[:app_root])

        options
      end

      def coverage_template(usage: "coverage template")
        options = {
          app_root: nil,
          rails_env: "production",
          write_path: nil,
          json: false,
        }

        parser = OptionParser.new do |parser|
          parser.banner = "Usage: rails-dependency-pruner #{usage} [options]"
          parser.on("--app PATH", "Rails app root") { |path| options[:app_root] = path }
          parser.on("--rails-env NAME", "Rails environment to template; defaults to production") { |env| options[:rails_env] = env }
          parser.on("--write PATH", "Write the YAML template") { |path| options[:write_path] = path }
          parser.on("--output PATH", "Alias for --write") { |path| options[:write_path] = path }
          parser.on("--json", "Print JSON output") { options[:json] = true }
          parser.on("-h", "--help", "Print help") do
            puts parser
            exit 0
          end
        end

        parser.parse!(argv)
        raise ArgumentError, "--app is required" if blank?(options[:app_root])

        options[:app_root] = File.expand_path(options.fetch(:app_root))
        options[:write_path] = app_relative_path(options.fetch(:app_root), options[:write_path]) if options[:write_path]
        options
      end

      def apply_boot_plan(usage: "apply boot-plan")
        options = {
          app_root: nil,
          rails_root: nil,
          scan_roots: AppUsage::DEFAULT_SCAN_ROOTS,
          frameworks: ConstantIndex::DEFAULT_FRAMEWORKS,
          profile_path: nil,
          runtime_evidence_paths: [],
          write_patch: nil,
          json: false,
        }

        parser = OptionParser.new do |parser|
          parser.banner = "Usage: rails-dependency-pruner #{usage} [options]"
          parser.on("--profile PATH", "Profile used for review context") { |path| options[:profile_path] = path }
          parser.on("--app PATH", "Rails app root") { |path| options[:app_root] = path }
          parser.on("--rails-root PATH", "Rails source checkout root for fixture/dev analysis") { |path| options[:rails_root] = path }
          parser.on("--scan ROOTS", "Comma-separated app-relative roots to scan") { |roots| options[:scan_roots] = split_csv(roots) }
          parser.on("--frameworks NAMES", "Comma-separated Rails framework directories to scan") { |names| options[:frameworks] = split_csv(names) }
          parser.on("--runtime-evidence PATHS", "Comma-separated runtime evidence JSON files") { |paths| options[:runtime_evidence_paths] = split_csv(paths) }
          parser.on("--patch PATH", "Alias for --write-patch") { |path| options[:write_patch] = path }
          parser.on("--write-patch PATH", "Write a reviewed boot-plan patch") { |path| options[:write_patch] = path }
          parser.on("--json", "Print JSON output") { options[:json] = true }
          parser.on("-h", "--help", "Print help") do
            puts parser
            exit 0
          end
        end

        parser.parse!(argv)
        options[:rails_root] ||= ENV["RAILS_ROOT_FOR_PRUNER"]
        raise ArgumentError, "--profile is required" if blank?(options[:profile_path])
        raise ArgumentError, "--app is required" if blank?(options[:app_root])

        options
      end

      def apply_early_boot_shim(usage: "apply early-boot-shim")
        options = {
          app_root: nil,
          write_patch: nil,
          json: false,
        }

        parser = OptionParser.new do |parser|
          parser.banner = "Usage: rails-dependency-pruner #{usage} [options]"
          parser.on("--app PATH", "Rails app root") { |path| options[:app_root] = path }
          parser.on("--patch PATH", "Alias for --write-patch") { |path| options[:write_patch] = path }
          parser.on("--write-patch PATH", "Write a reviewed config/boot.rb patch") { |path| options[:write_patch] = path }
          parser.on("--json", "Print JSON output") { options[:json] = true }
          parser.on("-h", "--help", "Print help") do
            puts parser
            exit 0
          end
        end

        parser.parse!(argv)
        raise ArgumentError, "--app is required" if blank?(options[:app_root])

        options
      end

      def rollout
        options = {
          app_root: Dir.pwd,
          profile_path: nil,
          coverage_path: nil,
          patch_path: nil,
          profile_target: "config/rails_dependency_pruner_profile.json",
          coverage_target: "config/pruner_coverage.yml",
          rails_env: CoverageTemplate::DEFAULT_RAILS_ENV,
          json: false,
        }

        parser = OptionParser.new do |parser|
          parser.banner = "Usage: rails-dependency-pruner rollout [options]"
          parser.on("--app PATH", "Rails app root; defaults to current directory") { |path| options[:app_root] = path }
          parser.on("--profile PATH", "Approved profile to include in the patch") { |path| options[:profile_path] = path }
          parser.on("--coverage PATH", "Reviewed coverage manifest to include; otherwise generate a template") { |path| options[:coverage_path] = path }
          parser.on("--patch PATH", "Write the production rollout patch") { |path| options[:patch_path] = path }
          parser.on("--profile-target PATH", "App-relative profile target; defaults to config/rails_dependency_pruner_profile.json") { |path| options[:profile_target] = path }
          parser.on("--coverage-target PATH", "App-relative coverage target; defaults to config/pruner_coverage.yml") { |path| options[:coverage_target] = path }
          parser.on("--rails-env NAME", "Coverage template Rails env; defaults to production") { |env| options[:rails_env] = env }
          parser.on("--json", "Print JSON output") { options[:json] = true }
          parser.on("-h", "--help", "Print help") do
            puts parser
            exit 0
          end
        end

        parser.parse!(argv)
        options[:app_root] = File.expand_path(options.fetch(:app_root))
        raise ArgumentError, "--profile is required" if blank?(options[:profile_path])
        raise ArgumentError, "--patch is required" if blank?(options[:patch_path])

        options[:profile_path] = input_path(options.fetch(:app_root), options.fetch(:profile_path))
        raise ArgumentError, "--profile does not exist" unless File.exist?(options.fetch(:profile_path))
        if options[:coverage_path]
          options[:coverage_path] = input_path(options.fetch(:app_root), options.fetch(:coverage_path))
          raise ArgumentError, "--coverage does not exist" unless File.exist?(options.fetch(:coverage_path))
        end
        options[:patch_path] = app_relative_path(options.fetch(:app_root), options.fetch(:patch_path))
        options
      end

      def measure_boot(usage: "measure")
        options = {
          app_root: nil,
          profile_path: nil,
          coverage_path: nil,
          variants: nil,
          runs: 5,
          request_rounds: 1,
          target: "application",
          skip_railties: [],
          request_paths: [],
          process_memory_details: false,
          object_memory: false,
          output_path: nil,
          markdown_path: nil,
          json: false,
        }

        parser = OptionParser.new do |parser|
          parser.banner = "Usage: rails-dependency-pruner #{usage} [options]"
          parser.on("--app PATH", "Rails app root") { |path| options[:app_root] = path }
          parser.on("--profile PATH", "Profile used by shadow/boot_prune/production variants") { |path| options[:profile_path] = path }
          parser.on("--coverage PATH", "Coverage manifest for measurement metadata and Rails env") { |path| options[:coverage_path] = path }
          parser.on("--variants NAMES", "Comma-separated variant names") { |names| options[:variants] = split_csv(names) }
          parser.on("--runs N", Integer, "Runs per variant") { |runs| options[:runs] = runs }
          parser.on("--request-rounds N", Integer, "Replay the request workload N times per process") { |n| options[:request_rounds] = n }
          parser.on("--target NAME", "Measure target: application, environment, or requests") { |target| options[:target] = target }
          parser.on("--skip-railties PATHS", "Comma-separated railties for skip_railties variants") { |paths| options[:skip_railties] = split_csv(paths) }
          parser.on("--request-paths PATHS", "Comma-separated paths for --target requests") { |paths| options[:request_paths] = split_csv(paths) }
          parser.on("--process-memory-details", "Collect platform-specific memory details such as macOS physical footprint") { options[:process_memory_details] = true }
          parser.on("--object-memory", "Collect ObjectSpace memsize by Ruby type and class") { options[:object_memory] = true }
          parser.on("--output PATH", "Write measurement JSON") { |path| options[:output_path] = path }
          parser.on("--markdown PATH", "Write measurement Markdown") { |path| options[:markdown_path] = path }
          parser.on("--json", "Print JSON output") { options[:json] = true }
          parser.on("-h", "--help", "Print help") do
            puts parser
            exit 0
          end
        end

        parser.parse!(argv)
        raise ArgumentError, "--app is required" if blank?(options[:app_root])
        options[:app_root] = File.expand_path(options.fetch(:app_root))
        if options[:profile_path]
          options[:profile_path] = input_path(options.fetch(:app_root), options.fetch(:profile_path))
          raise ArgumentError, "--profile does not exist" unless File.exist?(options.fetch(:profile_path))
        end
        if options[:coverage_path]
          options[:coverage_path] = input_path(options.fetch(:app_root), options.fetch(:coverage_path))
          raise ArgumentError, "--coverage does not exist" unless File.exist?(options.fetch(:coverage_path))
        end
        raise ArgumentError, "--request-rounds must be positive" unless options.fetch(:request_rounds).positive?
        raise ArgumentError, "--runs must be positive" unless options.fetch(:runs).positive?
        options[:variants] ||= default_measurement_variants(options[:profile_path])
        variants = options.fetch(:variants)
        supported = %w[baseline shadow boot_prune canary production no_eager_load skip_railties no_eager_load_skip_railties process_warmup]
        unknown = variants - supported
        raise ArgumentError, "Unknown measurement variants: #{unknown.join(", ")}" if unknown.any?
        needs_profile = (variants & %w[shadow boot_prune canary production]).any?
        raise ArgumentError, "Profile measurement requires --profile" if needs_profile && !options[:profile_path]
        raise ArgumentError, "--variants must not be empty" if options.fetch(:variants).empty?
        raise ArgumentError, "--target must be application, environment, or requests" unless Measurement::Runner::TARGETS.include?(options.fetch(:target))
        if options.fetch(:target) == "requests" && options.fetch(:request_paths).empty? && options[:coverage_path]
          options[:request_paths] = coverage_request_paths(options.fetch(:coverage_path))
        end
        if options.fetch(:target) == "requests" && options.fetch(:request_paths).empty?
          raise ArgumentError, "--request-paths or reviewed coverage requests are required for --target requests"
        end
        if (options.fetch(:variants) & %w[skip_railties no_eager_load_skip_railties]).any? && options.fetch(:skip_railties).empty?
          raise ArgumentError, "--skip-railties is required for skip_railties variants"
        end

        options
      end

      def measure_ablation(usage: "measure ablation")
        options = {
          app_root: nil,
          profile_path: nil,
          coverage_path: nil,
          runs: 5,
          request_rounds: 1,
          target: "application",
          request_paths: [],
          process_memory_details: false,
          object_memory: false,
          output_path: nil,
          markdown_path: nil,
          json: false,
        }

        parser = OptionParser.new do |parser|
          parser.banner = "Usage: rails-dependency-pruner #{usage} [options]"
          parser.on("--app PATH", "Rails app root") { |path| options[:app_root] = path }
          parser.on("--profile PATH", "Approved/source profile to ablate") { |path| options[:profile_path] = path }
          parser.on("--coverage PATH", "Coverage manifest used to approve the profile") { |path| options[:coverage_path] = path }
          parser.on("--runs N", Integer, "Runs per variant") { |runs| options[:runs] = runs }
          parser.on("--request-rounds N", Integer, "Replay the request workload N times per process") { |n| options[:request_rounds] = n }
          parser.on("--target NAME", "Measure target: application, environment, or requests") { |target| options[:target] = target }
          parser.on("--request-paths PATHS", "Comma-separated paths for --target requests") { |paths| options[:request_paths] = split_csv(paths) }
          parser.on("--process-memory-details", "Collect platform-specific memory details such as macOS physical footprint") { options[:process_memory_details] = true }
          parser.on("--object-memory", "Collect ObjectSpace memsize by Ruby type and class") { options[:object_memory] = true }
          parser.on("--output PATH", "Write ablation JSON") { |path| options[:output_path] = path }
          parser.on("--markdown PATH", "Write ablation Markdown") { |path| options[:markdown_path] = path }
          parser.on("--json", "Print JSON output") { options[:json] = true }
          parser.on("-h", "--help", "Print help") do
            puts parser
            exit 0
          end
        end

        parser.parse!(argv)
        raise ArgumentError, "--app is required" if blank?(options[:app_root])
        options[:app_root] = File.expand_path(options.fetch(:app_root))
        raise ArgumentError, "--profile is required" if blank?(options[:profile_path])
        options[:profile_path] = input_path(options.fetch(:app_root), options.fetch(:profile_path))
        raise ArgumentError, "--profile does not exist" unless File.exist?(options.fetch(:profile_path))
        if options[:coverage_path]
          options[:coverage_path] = input_path(options.fetch(:app_root), options.fetch(:coverage_path))
          raise ArgumentError, "--coverage does not exist" unless File.exist?(options.fetch(:coverage_path))
        end
        raise ArgumentError, "--request-rounds must be positive" unless options.fetch(:request_rounds).positive?
        raise ArgumentError, "--runs must be positive" unless options.fetch(:runs).positive?
        raise ArgumentError, "--target must be application, environment, or requests" unless Measurement::Runner::TARGETS.include?(options.fetch(:target))
        if options.fetch(:target) == "requests" && options.fetch(:request_paths).empty? && options[:coverage_path]
          options[:request_paths] = coverage_request_paths(options.fetch(:coverage_path))
        end
        if options.fetch(:target) == "requests" && options.fetch(:request_paths).empty?
          raise ArgumentError, "--request-paths or reviewed coverage requests are required for --target requests"
        end

        options
      end

      def runtime_collect(usage: "runtime collect")
        options = {
          app_root: nil,
          coverage_path: nil,
          output_path: nil,
          command: nil,
          rails_root: nil,
          json: false,
        }

        parser = OptionParser.new do |parser|
          parser.banner = "Usage: rails-dependency-pruner #{usage} [options]"
          parser.on("--app PATH", "Rails app root") { |path| options[:app_root] = path }
          parser.on("--coverage PATH", "Coverage manifest for metadata and default request workload") { |path| options[:coverage_path] = path }
          parser.on("--output PATH", "Write runtime evidence JSON") { |path| options[:output_path] = path }
          parser.on("--command COMMAND", "Command to run with runtime recorder preloaded") { |command| options[:command] = command }
          parser.on("--rails-root PATH", "Rails source root or path-list for runtime filtering") { |path| options[:rails_root] = path }
          parser.on("--json", "Print JSON output") { options[:json] = true }
          parser.on("-h", "--help", "Print help") do
            puts parser
            exit 0
          end
        end

        parser.parse!(argv)
        raise ArgumentError, "--app is required" if blank?(options[:app_root])
        raise ArgumentError, "--output is required" if blank?(options[:output_path])
        raise ArgumentError, "--coverage does not exist" if options[:coverage_path] && !File.exist?(app_relative_path(options.fetch(:app_root), options[:coverage_path]))
        options[:rails_root] ||= ENV["RAILS_ROOT_FOR_PRUNER"]

        options
      end

      private
        def split_csv(value)
          value.split(",").map(&:strip).reject(&:empty?)
        end

        def app_relative_path(app_root, path)
          File.absolute_path(path, app_root)
        end

        def input_path(app_root, path)
          return File.expand_path(path) if Pathname.new(path).absolute?

          current_path = File.expand_path(path)
          return current_path if File.exist?(current_path)

          app_relative_path(app_root, path)
        end

        def default_measurement_variants(profile_path)
          return ["baseline"] unless profile_path

          profile = Profile.load(profile_path)
          return %w[baseline boot_prune] unless profile.payload.dig("fingerprints", "source_manifest_sha256")
          return %w[baseline production] if profile.payload.dig("safety", "production_allowed")

          %w[baseline canary]
        end

        def coverage_request_paths(path)
          CoverageManifest.load(path).request_entries.map { |entry| entry.fetch("path") }.uniq
        end

        def blank?(value)
          value.nil? || value.to_s.empty?
        end
    end
  end
end
