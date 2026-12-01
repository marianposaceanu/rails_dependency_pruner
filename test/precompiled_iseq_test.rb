# frozen_string_literal: true

require_relative "test_helper"
require "rails_dependency_pruner/precompiled_iseq"
require "open3"
require "json"

class PrecompiledIseqTest < Minitest::Test
  def test_planning_checks_the_deployment_bundle_and_respects_app_owned_bootsnap
    Dir.mktmpdir do |dir|
      root = Pathname(dir)
      root.join("config").mkpath
      assert_raises(ArgumentError) { RailsDependencyPruner::PrecompiledIseq.validate_app!(root) }
      root.join("Gemfile.lock").write("GEM\n  specs:\n    bootsnap (1.26.2)\n")
      RailsDependencyPruner::PrecompiledIseq.validate_app!(root)
      assert_raises(ArgumentError) { RailsDependencyPruner::PrecompiledIseq.install!(root) }
      root.join("config/boot.rb").write(%(require "bootsnap/setup"\n))
      error = assert_raises(ArgumentError) { RailsDependencyPruner::PrecompiledIseq.validate_app!(root) }
      assert_includes error.message, "already configures Bootsnap"
    end
  end

  def test_a_real_precompiled_cache_is_read_only_and_compiles_changed_or_missing_entries
    Dir.mktmpdir do |dir|
      root = Pathname(dir)
      cache = RailsDependencyPruner::PrecompiledIseq::CACHE_DIRECTORY
      root.join("lib").mkpath
      root.join("lib/cached.rb").write("CACHED_VALUE = 13")
      changed = root.join("lib/changed.rb")
      changed.write("CHANGED_VALUE = 14")
      _, error, status = Open3.capture3(
        Gem.ruby, Gem.bin_path("bootsnap", "bootsnap"), "--cache-dir", cache,
        "precompile", "-j", "0", "--no-yaml", "lib", chdir: dir,
      )
      assert status.success?, error
      snapshot = -> { root.join(cache).glob("**/*").select(&:file?).to_h { |path| [path, path.binread] } }
      before = snapshot.call
      refute_empty before
      changed.write("CHANGED_VALUE = 150")
      File.utime(Time.now + 5, Time.now + 5, changed)
      root.join("lib/new.rb").write("NEW_VALUE = 16")
      script = <<~'SCRIPT'
        RailsDependencyPruner::PrecompiledIseq.install!(Dir.pwd)
        counts = Hash.new(0)
        Bootsnap.instrumentation = ->(event, _) { counts[event] += 1 }
        %w[cached changed new].each { |name| require File.expand_path("lib/#{name}") }
        puts JSON.generate([[CACHED_VALUE, CHANGED_VALUE, NEW_VALUE], counts])
      SCRIPT
      lib = File.expand_path("../lib", __dir__)
      stdout, error, status = Open3.capture3(
        Gem.ruby, "-I#{lib}", "-rjson", "-rrails_dependency_pruner/precompiled_iseq", "-e", script, chdir: dir,
      )
      assert status.success?, error
      values, events = JSON.parse(stdout)
      assert_equal [13, 150, 16], values
      %w[hit stale miss].each { |event| assert_operator events.fetch(event), :>=, 1 }
      assert_equal before, snapshot.call
    end
  end
end
