# frozen_string_literal: true

require "json"
require "fileutils"
require "pathname"

require_relative "../coverage_template"
require_relative "../profile"
require_relative "early_boot_patch"

module RailsDependencyPruner
  module Apply
    class RolloutPatch
      PROFILE_TARGET = "config/rails_dependency_pruner_profile.json"
      COVERAGE_TARGET = "config/pruner_coverage.yml"

      attr_reader :app_root, :profile_path, :coverage_path, :profile_target, :coverage_target, :rails_env

      def initialize(app_root:, profile_path:, coverage_path: nil, profile_target: PROFILE_TARGET, coverage_target: COVERAGE_TARGET, rails_env: CoverageTemplate::DEFAULT_RAILS_ENV)
        @app_root = Pathname.new(app_root).expand_path
        @profile_path = Pathname.new(profile_path).expand_path
        @coverage_path = coverage_path && Pathname.new(coverage_path).expand_path
        @profile_target = profile_target.to_s
        @coverage_target = coverage_target.to_s
        @rails_env = rails_env.to_s
      end

      def write(path)
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, source)
      end

      def to_h
        {
          "profile_id" => profile.profile_id,
          "profile_source" => profile_path.to_s,
          "profile_target" => profile_target,
          "coverage_source" => coverage_source_label,
          "coverage_target" => coverage_target,
          "rails_env" => rails_env,
          "sections" => sections,
        }
      end

      def source
        patch_entries.map { |_section, patch_source| patch_source }.join("\n")
      end

      private
        def profile
          @profile ||= Profile.load(profile_path)
        end

        def early_boot_patch_source
          shim = EarlyBootPatch.new(app_root: app_root)
          case shim.to_h.fetch("status")
          when "already_installed"
            nil
          when "patch_available"
            if profile.payload.dig("safety", "production_allowed") == true
              raise ArgumentError, "Stage the early boot shim before approval: run shim --app APP --patch integration.patch, apply it, then plan, measure and approve on those sources"
            end
            shim.source
          else
            raise ArgumentError, "Cannot stage early boot: #{shim.to_h.fetch("reason")}"
          end
        end

        def profile_source
          profile.deterministic? ? profile.canonical_json : "#{JSON.pretty_generate(profile.payload)}\n"
        end

        def coverage_source
          if coverage_path
            File.read(coverage_path)
          else
            CoverageTemplate.new(app_root: app_root, rails_env: rails_env).to_yaml
          end
        end

        def coverage_source_label
          coverage_path ? coverage_path.to_s : "generated_template"
        end

        def file_patch(relative, new_content)
          path = app_root.join(relative)
          if path.file?
            UnifiedDiff.for_file(relative, path, new_content)
          else
            UnifiedDiff.for_file(relative, File::NULL, new_content)
          end
        end

        def sections
          patch_entries.map(&:first)
        end

        def patch_entries
          @patch_entries ||= [
            ["early_boot_shim", early_boot_patch_source],
            ["profile", file_patch(profile_target, profile_source)],
            ["coverage_manifest", file_patch(coverage_target, coverage_source)],
          ].select { |_section, patch_source| patch_source && !patch_source.empty? }
        end
    end
  end
end
