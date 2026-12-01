# frozen_string_literal: true

require_relative "test_helper"
require "rails_dependency_pruner/static_file_paths"

class StaticFilePathsTest < Minitest::Test
  def test_only_bounded_literal_read_paths_are_retained
    paths = %w[/news?query=private /news /../tmp /a/./b /:id /%20] + ["/" + "a" * 512]
    requests = paths.map { |path| { "path" => path, "method" => "GET" } }
    requests << { "path" => "/elsewhere", "method" => "POST" }
    requests << { "path" => "/", "method" => "HEAD" }
    assert_equal %w[/ /news], RailsDependencyPruner::StaticFilePaths.reviewed_paths(requests)

    requests = 200.times.map { |n| { "path" => "/items/#{n}", "method" => "GET" } }
    assert_equal 128, RailsDependencyPruner::StaticFilePaths.reviewed_paths(requests).size
  end

  def test_misses_are_rechecked_and_rails_still_serves_new_files_and_other_roots
    require "action_controller"
    require "action_dispatch/middleware/static"
    require "rack/mock"

    Dir.mktmpdir do |root|
      other_root = File.join(root, "other")
      Dir.mkdir(other_root)
      File.write(File.join(other_root, "news.html"), "another root")
      fallback = ->(_env) { [404, {}, ["dynamic"]] }
      request = Rack::MockRequest.new(ActionDispatch::Static.new(fallback, root))
      other = Rack::MockRequest.new(ActionDispatch::Static.new(fallback, other_root))
      original = ActionDispatch::FileHandler.instance_method(:file_readable?)
      assert_equal 404, request.get("/news").status
      RailsDependencyPruner::StaticFilePaths.install!(root, ["/news"])
      refute_equal original, ActionDispatch::FileHandler.instance_method(:file_readable?)
      assert_equal 404, request.head("/news").status
      assert_equal "another root", other.get("/news").body

      filename = File.join(root, "news.html")
      File.write(filename, "published")
      File.write(filename + ".gz", "encoded bytes")
      assert_equal "published", request.get("/news").body
      assert_equal 200, request.head("/news").status
      compressed = request.get("/news", "HTTP_ACCEPT_ENCODING" => "gzip")
      assert_equal "gzip", compressed["content-encoding"]
      assert_equal "encoded bytes", compressed.body
      File.unlink(filename, filename + ".gz")
      assert_equal 404, request.get("/news").status
    end
  end
end
