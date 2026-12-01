# frozen_string_literal: true

require "json"
require "fileutils"
require "digest"
require "time"

require_relative "canonical_json"
require_relative "profile_schema"
require_relative "profile_context"
require_relative "profile_validator"
require_relative "gem_policy_registry"
require_relative "transform_registry"
require_relative "safety_policy"

module RailsDependencyPruner
  class Profile
    SCHEMA_VERSION = 1
    LEGACY_DETERMINISTIC_SCHEMA_VERSION = 2
    DETERMINISTIC_SCHEMA_VERSION = 3
    EXTREME_CONFIG_NAMESPACES = {
      "action_mailbox/engine" => "action_mailbox",
      "action_mailer/railtie" => "action_mailer",
      "active_job/railtie" => "active_job",
      "active_storage/engine" => "active_storage",
    }.freeze

    attr_reader :payload

    def initialize(payload)
      @payload = payload
    end

    def self.from_planner(planner)
      new(
        "schema_version" => SCHEMA_VERSION,
        "generated_at" => Time.now.utc.iso8601,
        "rails_version" => planner.index.source.version,
        "source" => planner.index.source.to_h,
        "app_root" => planner.usage.app_root.to_s,
        "rails_constants_count" => planner.index.definitions.length,
        "direct_rails_constants_count" => planner.usage.direct_rails_constants.length,
        "runtime_rails_constants_count" => planner.runtime_constants.length,
        "used_constants_count" => planner.used_constants.length,
        "unused_constants_count" => planner.unused_constants.length,
        "unused_features_count" => planner.unused_features.length,
        "unused_constants" => planner.unused_constants.to_a.sort,
        "unused_features" => planner.unused_features,
        "unused_require_paths" => planner.unused_require_paths,
        "unused_require_path_provenance" => planner.unused_require_path_provenance,
        "feature_matches" => planner.usage.feature_matches,
        "config_matches" => planner.usage.sorted_config_matches,
        "route_matches" => planner.usage.sorted_route_matches,
        "dynamic_matches" => planner.usage.sorted_dynamic_matches,
        "require_matches" => planner.usage.sorted_require_matches,
        "runtime_memory" => planner.runtime_memory,
        "runtime_memory_summary" => planner.runtime_memory_summary.to_h,
        "runtime_rails_application" => planner.runtime_rails_application,
        "runtime_event_summary" => planner.runtime_event_summary,
        "runtime_evidence_limits" => planner.runtime_evidence_limits,
        "runtime_evidence_truncation" => planner.runtime_evidence_truncation,
      )
    end

    def self.deterministic_from_planner(planner, runtime_evidence_paths: [], coverage_path: nil, mode: "guard", boot_plan: nil, explanations: nil, extreme_boot: nil)
      context = ProfileContext.from_planner(
        planner,
        runtime_evidence_paths: runtime_evidence_paths,
        coverage_path: coverage_path,
      )
      boot_plan_payload = boot_plan&.to_h || {}
      extreme_boot_payload = normalize_extreme_boot(extreme_boot)
      if extreme_boot_payload["noop_railties"]
        require_relative "noop_railties"
        extreme_boot_payload["noop_railties"] = NoopRailties.reviewed_paths(
          coverage: context.coverage_manifest, boot_plan: boot_plan_payload,
          usage: planner.usage, applications: planner.runtime_rails_application,
        )
        NoopRailties.validate_modes!(extreme_boot_payload["noop_railties"], extreme_boot_payload)
      end
      if extreme_boot_payload["precompiled_iseq"]
        require_relative "precompiled_iseq"
        PrecompiledIseq.validate_app!(context.app_root)
      end
      tunes_requests = extreme_boot_payload["warm_router"] || extreme_boot_payload["cache_static_paths"]
      retains_action_pack = Array(boot_plan_payload["required_frameworks"]).include?("actionpack")
      if tunes_requests && !retains_action_pack
        raise ArgumentError, "Router warmup and static path caching require a plan retaining Action Pack"
      end
      if extreme_boot_payload.delete("cache_static_paths")
        require_relative "static_file_paths"
        paths = StaticFilePaths.reviewed_paths(context.coverage_manifest&.request_entries || [])
        raise ArgumentError, "--cache-static-paths requires reviewed literal GET or HEAD request paths" if paths.empty?

        extreme_boot_payload["static_file_paths"] = paths
      end
      if extreme_boot_payload["warm_active_record"]
        retained = Array(boot_plan_payload["required_frameworks"]).include?("activerecord")
        raise ArgumentError, "--warm-active-record requires a plan retaining Active Record" unless retained
        if !extreme_boot_payload.fetch("disable_eager_load")
          raise ArgumentError, "--warm-active-record requires --disable-eager-load"
        end
      end
      lazy_gem_policies = structured_lazy_gems(extreme_boot_payload.fetch("lazy_gems"))
      safety_overrides = context.safety_overrides_context
      payload = {
        "schema_version" => DETERMINISTIC_SCHEMA_VERSION,
        "profile_id" => nil,
        "tool" => context.tool_context,
        "environment" => context.environment_context,
        "fingerprints" => context.fingerprints_context,
        "mode" => mode,
        "ruby" => context.ruby_context,
        "rails" => context.rails_context,
        "bundler" => context.bundler_context,
        "app" => context.app_context,
        "analysis" => context.analysis_context.merge(
          "parse_errors" => {
            "rails" => planner.index.parse_errors,
            "app" => planner.usage.parse_errors,
          },
        ),
        "evidence" => context.evidence_context,
        "feature_matches" => planner.usage.feature_matches,
        "config_matches" => planner.usage.sorted_config_matches,
        "route_matches" => planner.usage.sorted_route_matches,
        "dynamic_matches" => planner.usage.sorted_dynamic_matches,
        "require_matches" => planner.usage.sorted_require_matches,
        "summary" => {
          "rails_constants_count" => planner.index.definitions.length,
          "direct_rails_constants_count" => planner.usage.direct_rails_constants.length,
          "runtime_rails_constants_count" => planner.runtime_constants.length,
          "used_constants_count" => planner.used_constants.length,
          "unused_constants_count" => planner.unused_constants.length,
          "unused_features_count" => planner.unused_features.length,
          "runtime_memory_summary" => planner.runtime_memory_summary.to_h,
          "runtime_rails_application" => planner.runtime_rails_application,
          "runtime_event_summary" => planner.runtime_event_summary,
          "runtime_evidence_limits" => planner.runtime_evidence_limits,
          "runtime_evidence_truncation" => planner.runtime_evidence_truncation,
        },
        "pruning" => {
          "disabled_frameworks" => Array(boot_plan_payload["pruned_frameworks"]),
          "disabled_railties" => Array(boot_plan_payload["pruned_railties"]),
          "disabled_initializers" => [],
          "disabled_require_paths" => planner.unused_require_paths,
          "disabled_require_path_provenance" => planner.unused_require_path_provenance,
          "disabled_constants" => planner.unused_constants.to_a.sort,
          "autoload_ignores" => Array(boot_plan_payload["autoload_ignores"]),
          "eager_load_ignores" => Array(boot_plan_payload["eager_load_ignores"]),
        },
        "boot_plan" => boot_plan_payload,
        "extreme_boot" => extreme_boot_payload,
        "lazy_gems" => lazy_gem_policies,
        "lazy_constants" => lazy_constants_for(lazy_gem_policies),
        "safety_policy" => context.safety_policy_context,
        "overrides" => safety_overrides,
        "safety" => {
          "always_keep" => [],
          "manual_keep" => [],
          "confidence_threshold" => 0.98,
          "production_allowed" => false,
          "approved_at" => nil,
          "approved_by" => nil,
          "verifier_version" => nil,
          "errors" => [],
          "warnings" => [],
          "failure_mode" => "raise",
        },
        "unexpected_event_policy" => "fail_in_canary_report_in_production",
        "explanations" => explanations || {},
      }
      memory_policy = context.memory_policy_context
      payload["memory_policy"] = memory_policy unless memory_policy.empty?
      payload["transforms"] = TransformRegistry.transforms_for_payload(payload)
      payload["expected_events"] = payload.fetch("transforms").flat_map { |transform| Array(transform["expected_events"]) }

      new(payload).tap do |profile|
        ProfileSchema.set_profile_id(profile.payload, profile.digest)
      end
    end

    def self.normalize_extreme_boot(extreme_boot)
      extreme_boot ||= {}
      disable_eager_load = extreme_boot[:disable_eager_load] || extreme_boot["disable_eager_load"]
      skip_railties = Array(extreme_boot[:skip_railties] || extreme_boot["skip_railties"]).map(&:to_s).reject(&:empty?).uniq.sort
      lazy_require_paths = Array(extreme_boot[:lazy_require_paths] || extreme_boot["lazy_require_paths"]).map(&:to_s).reject(&:empty?).uniq.sort
      lazy_gems = Array(extreme_boot[:lazy_gems] || extreme_boot["lazy_gems"]).map(&:to_s).reject(&:empty?).uniq.sort

      settings = {
        "disable_eager_load" => disable_eager_load == true,
        "skip_railties" => skip_railties,
        "lazy_require_paths" => lazy_require_paths,
        "lazy_gems" => lazy_gems,
        "config_namespace_stubs" => skip_railties.filter_map { |railtie| EXTREME_CONFIG_NAMESPACES[railtie] }.uniq.sort,
      }
      settings["noop_railties"] = true if extreme_boot[:noop_railties] || extreme_boot["noop_railties"]
      settings["precompiled_iseq"] = true if extreme_boot[:precompiled_iseq] || extreme_boot["precompiled_iseq"]
      settings["cache_static_paths"] = true if extreme_boot[:cache_static_paths] || extreme_boot["cache_static_paths"]
      settings["warm_router"] = true if extreme_boot[:warm_router] || extreme_boot["warm_router"]
      settings["warm_active_record"] = true if extreme_boot[:warm_active_record] || extreme_boot["warm_active_record"]
      settings
    end

    private_class_method :normalize_extreme_boot

    def self.structured_lazy_gems(names)
      registry = GemPolicyRegistry.default
      names.each_with_object({}) do |name, policies|
        policy = registry.policy_for(name)
        policy_payload = policy&.to_h || {
          "name" => name,
          "class" => "unsafe_unknown",
          "risk" => "unknown",
          "strategies" => [],
          "production_rule" => "Unknown gems are not eligible for production",
        }
        strategies = Array(policy_payload["strategies"]).map(&:to_s).sort
        policies[name] = policy_payload.merge(
          "gem" => name,
          "strategy" => primary_lazy_gem_strategy(strategies),
          "strategies" => strategies,
          "boot_require_blocked" => true,
          "high_risk" => policy_payload["risk"] == "high",
        )
      end.sort.to_h
    end

    def self.primary_lazy_gem_strategy(strategies)
      return "lazy_constant" if strategies.include?("lazy_constant")
      return "noop_shim" if strategies.include?("noop_shim")
      return "disabled_in_profile" if strategies.include?("disabled_in_profile")

      strategies.first || "unsupported"
    end

    def self.lazy_constants_for(lazy_gem_policies)
      lazy_gem_policies.each_with_object({}) do |(gem_name, policy), constants|
        next unless Array(policy["strategies"]).include?("lazy_constant")
        next if policy["require"].to_s.empty?

        Array(policy["constants"]).each do |constant|
          constants[constant.to_s] = {
            "gem" => gem_name,
            "require" => policy.fetch("require"),
            "allowed_phases" => Array(policy["allowed_phases"]).map(&:to_s),
            "disallowed_phases" => Array(policy["disallowed_phases"]).map(&:to_s),
          }
        end
      end.sort.to_h
    end

    private_class_method :structured_lazy_gems, :primary_lazy_gem_strategy, :lazy_constants_for

    def self.load(path)
      new(JSON.parse(File.read(path)))
    end

    def write(path)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, deterministic? ? canonical_json : JSON.pretty_generate(payload))
    end

    def unused_constants
      Array(payload.dig("pruning", "disabled_constants") || payload.fetch("unused_constants"))
    end

    def unused_require_paths
      Array(payload.dig("pruning", "disabled_require_paths") || payload["unused_require_paths"])
    end

    def rails_version
      payload.dig("rails", "version") || payload["rails_version"]
    end

    def schema_version
      payload["schema_version"]
    end

    def profile_id
      ProfileSchema.profile_id(payload)
    end

    def deterministic?
      ProfileSchema.deterministic_schema?(schema_version)
    end

    def canonical_json
      CanonicalJson.dump(payload)
    end

    # Approval adds release metadata to an already measured candidate. Rebuild
    # its original digest so evidence can be checked again after approval.
    def measurement_candidate_id
      return profile_id unless payload.dig("safety", "production_allowed") == true

      candidate = payload.merge("safety" => payload.fetch("safety").merge(
        "production_allowed" => false,
        "approved_at" => nil,
        "approved_by" => nil,
        "verifier_version" => nil,
        "errors" => [],
        "warnings" => [],
      ))
      candidate["transforms"] = Array(payload["transforms"]).map do |transform|
        next transform unless transform["id"] == "disable_eager_load"

        transform.reject { |key, _| EAGER_LOAD_MEASUREMENT_FIELDS.include?(key) }
      end
      self.class.new(candidate).digest
    end

    EAGER_LOAD_MEASUREMENT_FIELDS = %w[
      measurement_target measurement_candidate_variant measured_saving_kb
      first_request_latency_ms_delta p95_latency_ms_delta p99_latency_ms_delta unexpected_autoloads
    ].freeze

    def approve_production!(approved_by: nil, report: nil, measurement: nil, approved_at: Time.now.utc.iso8601)
      verified = report && report["verified"] == true && report["production_allowed"] == true
      if !verified || report.dig("profile", "profile_id") != profile_id
        raise ArgumentError, "approval requires a passing production verification of the same profile"
      end
      payload["safety"] ||= {}
      payload["safety"]["production_allowed"] = true
      payload["safety"]["approved_at"] = approved_at
      payload["safety"]["approved_by"] = approved_by || ENV["RAILS_DEPENDENCY_PRUNER_APPROVED_BY"] || ENV["USER"]
      payload["safety"]["verifier_version"] = RailsDependencyPruner::VERSION
      payload["safety"]["errors"] = Array(report && report["errors"])
      payload["safety"]["warnings"] = Array(report && report["warnings"])
      annotate_transform_measurements!(report: report, measurement: measurement)
      ProfileSchema.set_profile_id(payload, digest)
      self
    end

    def annotate_transform_measurements!(report:, measurement:)
      annotate_disable_eager_load_measurement!(report: report, measurement: measurement)
    end

    def annotate_disable_eager_load_measurement!(report:, measurement:)
      return unless payload.dig("extreme_boot", "disable_eager_load") == true

      transform = Array(payload["transforms"]).find { |entry| entry["id"] == "disable_eager_load" }
      return unless transform

      summary = report&.dig("production_risks", "memory_policy", "measurement")
      return unless summary.is_a?(Hash) && summary.key?("saved_kb")

      candidate = summary["candidate_variant"].to_s
      candidate = "boot_prune" if candidate.empty?
      latency = summary["latency"] || {}

      transform["measurement_target"] = measurement && measurement["target"]
      transform["measurement_candidate_variant"] = candidate
      transform["measured_saving_kb"] = summary["saved_kb"]
      transform["first_request_latency_ms_delta"] = latency.dig("first_request", "delta_ms")
      transform["p95_latency_ms_delta"] = latency.dig("request_p95", "delta_ms") || latency.dig("warmed_p95", "delta_ms")
      transform["p99_latency_ms_delta"] = latency.dig("request_p99", "delta_ms") || latency.dig("warmed_p99", "delta_ms")
      transform["unexpected_autoloads"] = measurement_unexpected_event_count(measurement&.dig("variants", candidate))
    end

    def measurement_unexpected_event_count(payload)
      return 0 unless payload.is_a?(Hash)

      [
        numeric_value(payload["unexpected_events_count"]),
        numeric_value(payload.dig("runtime_event_summary", "unexpected_events_count")),
        Array(payload["unexpected_events"]).length,
      ].compact.map(&:to_i).max || 0
    end

    def numeric_value(value)
      return value if value.is_a?(Numeric)
      return if value.nil? || value.to_s.empty?

      Float(value)
    rescue ArgumentError, TypeError
      nil
    end

    def digest
      digest_payload = if schema_version == LEGACY_DETERMINISTIC_SCHEMA_VERSION && !payload.key?("fingerprints")
        payload.merge("profile_id" => nil)
      else
        ProfileSchema.digest_payload(payload)
      end
      "sha256:#{Digest::SHA256.hexdigest(CanonicalJson.digestible(digest_payload))}"
    end

    def validate!(context)
      ProfileValidator.new(profile: self, context: context).validate!
    end
  end
end
