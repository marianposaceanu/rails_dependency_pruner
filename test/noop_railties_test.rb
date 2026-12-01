# frozen_string_literal: true

require_relative "test_helper"
require "rails_dependency_pruner/noop_railties"

class NoopRailtiesTest < Minitest::Test
  def setup
    @root = Pathname(Dir.mktmpdir)
    @plan = RailsDependencyPruner::BootPlan.new(required_frameworks: [], pruned_frameworks: %w[actioncable actionmailbox actiontext]).to_h
    index = RailsDependencyPruner::ConstantIndex.new(rails_root: File.join(__dir__, "fixtures/fake_rails"), frameworks: [])
    @usage = RailsDependencyPruner::AppUsage.new(app_root: @root, index: index)
    @coverage = { "version" => 2, "optional_railties" => { "review_required" => false, "unused" => ["actioncable"] } }
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def test_a_review_can_explicitly_choose_no_engines
    @coverage["optional_railties"]["unused"] = []
    assert_empty reviewed_paths
    @coverage["optional_railties"]["review_required"] = true
    assert_raises(ArgumentError) { reviewed_paths }
    @coverage["optional_railties"] = { "review_required" => false, "unused" => ["activerecord"] }
    assert_raises(ArgumentError) { reviewed_paths }
  end

  def test_either_retained_engine_or_workload_evidence_rejects_a_marker
    @plan["required_frameworks"] = ["actioncable"]
    assert_raises(ArgumentError) { reviewed_paths }
    @plan["required_frameworks"].clear
    assert_equal ["action_cable/engine"], reviewed_paths
    assert_raises(ArgumentError) { reviewed_paths([{ "routes" => [{ "path" => "/cable" }] }]) }
    @coverage["channels"] = { "review_required" => false, "classes" => ["UpdatesChannel"] }
    assert_raises(ArgumentError) { reviewed_paths }
  end

  def test_other_boot_flags_cannot_turn_later_engine_requires_into_silent_skips
    paths = reviewed_paths
    assert_raises(ArgumentError) { RailsDependencyPruner::NoopRailties.validate_modes!(paths, "skip_railties" => ["/lib/action_cable/engine.rb"]) }
    assert_raises(ArgumentError) { RailsDependencyPruner::NoopRailties.validate_modes!(paths, "lazy_require_paths" => ["action_cable/engine"]) }
  end

  def test_even_an_unrecognized_channel_file_requires_review
    @root.join("app/channels").mkpath
    @root.join("app/channels/extra.rb").write("# Loaded indirectly\n")
    assert_raises(ArgumentError) { reviewed_paths }
  end

  private
    def reviewed_paths(applications = [])
      manifest = RailsDependencyPruner::CoverageManifest.new(path: @root.join("coverage.yml"), payload: @coverage)
      RailsDependencyPruner::NoopRailties.reviewed_paths(coverage: manifest, boot_plan: @plan, usage: @usage, applications: applications)
    end
end
