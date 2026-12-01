# frozen_string_literal: true

module RailsDependencyPruner
  module PrecompiledIseq
    CACHE_DIRECTORY = "vendor/pruner-cache"
    EXISTING_SETUP = /^\s*(?:require\s*\(?\s*["']bootsnap\/setup["']|Bootsnap\.setup\b)/

    module_function

    def validate_app!(root)
      raise ArgumentError, "--precompiled-iseq requires CRuby" unless RUBY_ENGINE == "ruby"

      lockfile = File.join(root, "Gemfile.lock")
      if !File.file?(lockfile) || !File.foreach(lockfile).any? { |line| line.match?(/^    bootsnap \(/) }
        raise ArgumentError, "Add bootsnap to the deployment bundle with require: false and lock it before planning"
      end
      boot = File.join(root, "config/boot.rb")
      if File.file?(boot) && File.foreach(boot).any? { |line| line.match?(EXISTING_SETUP) }
        raise ArgumentError, "The app already configures Bootsnap. Precompile its existing cache with bundle exec bootsnap"
      end
      if File.file?(File.join(root, "config/bootsnap.rb")) || ENV["BOOTSNAP_CONFIG"]
        raise ArgumentError, "Use the app's own Bootsnap setup for its custom compiler configuration"
      end
    end

    def install!(root)
      cache = File.join(root, CACHE_DIRECTORY)
      if !File.directory?(File.join(cache, "bootsnap/compile-cache-iseq"))
        raise ArgumentError, "Precompile the deployment bundle into #{CACHE_DIRECTORY} before enabling this profile"
      end

      if !Gem.loaded_specs.key?("bootsnap")
        raise ArgumentError, "Enable bootsnap in the deployed bundle before using --precompiled-iseq"
      end
      require "bootsnap"
      if Bootsnap.cache_dir
        raise ArgumentError, "The app already configured Bootsnap at #{Bootsnap.cache_dir}"
      end

      Bootsnap.setup(
        cache_dir: cache,
        development_mode: false,
        load_path_cache: false,
        compile_cache_iseq: true,
        compile_cache_yaml: false,
        readonly: true,
      )
    end
  end
end
