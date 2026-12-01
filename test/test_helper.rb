# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)

require "minitest/autorun"
require "fileutils"
require "pathname"
require "tmpdir"

require "rails_dependency_pruner"

module ReleaseProfileFixture
  def deployment_context(root, rails_env:)
    context = RailsDependencyPruner::ProfileContext.build(app_root: root, scan_roots: [], frameworks: [])
    {
      "tool" => context.tool_context,
      "environment" => context.environment_context.merge("rails_env" => rails_env),
      "fingerprints" => context.fingerprints_context,
    }
  end
end
