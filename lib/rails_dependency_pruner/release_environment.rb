# frozen_string_literal: true

require "bundler/version"

module RailsDependencyPruner
  module ReleaseEnvironment
    REQUIRED_VALUES = %w[ruby_version rails_version bundler_version platform rails_env].freeze
    REQUIRED_KEYS = (REQUIRED_VALUES + %w[bundle_without bundle_with]).freeze

    module_function

    def current(rails_version:, rails_env:)
      environment = {
        "ruby_version" => RUBY_VERSION,
        "rails_version" => rails_version,
        "bundler_version" => Bundler::VERSION,
        "platform" => RUBY_PLATFORM,
        "rails_env" => rails_env,
        "bundle_without" => ENV["BUNDLE_WITHOUT"],
        "bundle_with" => ENV["BUNDLE_WITH"],
      }
      settings = ENV.select { |name, _| name.start_with?("RUBY_GC_", "RUBY_YJIT_") }
      environment["ruby_vm_settings"] = settings if settings.any?
      environment
    end

    def complete?(environment)
      return false unless environment.is_a?(Hash)
      return false if REQUIRED_KEYS.any? { |key| !environment.key?(key) }

      REQUIRED_VALUES.all? { |key| environment[key].is_a?(String) && !environment[key].empty? }
    end
  end
end
