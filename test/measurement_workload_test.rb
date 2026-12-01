# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "json"

class MeasurementWorkloadTest < Minitest::Test
  def test_replays_reviewed_post_and_rejects_an_incorrect_success_response
    Dir.mktmpdir do |dir|
      config = File.join(dir, "config")
      FileUtils.mkdir_p(config)
      File.write(File.join(config, "application.rb"), <<~'APP')
        require "rack"
        module Rails
          def self.application
            self
          end

          def self.initialize!
            RubyVM::YJIT.enable if defined?(RubyVM::YJIT.enable)
            File.write("observed-yjit", RailsDependencyPruner::ReleaseEnvironment.yjit_enabled?.to_s)
          end

          def self.call(env)
            request = Rack::Request.new(env)
            status = request.post? && request.host == "admin.example.com" ? 201 : 403
            [status, { "content-type" => "text/plain" }, ["created"]]
          end
        end
      APP
      coverage = File.join(dir, "coverage.yml")
      manifest = <<~YAML
        version: 2
        requests:
          - method: POST
            host: admin.example.com
            path: /items
            expected_status: 201
            body_contains: created
      YAML
      File.write(coverage, manifest)
      executable = File.expand_path("../exe/rails-dependency-pruner", __dir__)
      command = [Gem.ruby, executable, "measure", "--app", dir, "--target", "requests",
        "--runs", "1", "--request-rounds", "3", "--coverage", coverage, "--json"]
      output, error, status = Open3.capture3(*command)
      assert status.success?, error
      baseline = JSON.parse(output).fetch("runs").fetch("baseline").first
      assert_equal [201, 201, 201], baseline.fetch("requests").map { |request| request.fetch("status") }
      observed = File.read(File.join(dir, "observed-yjit")) == "true"
      assert_equal observed, baseline.fetch("post_init_yjit_enabled")
      assert_equal 2, baseline.fetch("warmed_request_count")
      assert_kind_of Numeric, baseline.dig("warmed_gc_per_request", "gc_time_ms")

      File.write(coverage, manifest.sub("body_contains: created", "body_contains: wrong"))
      output, _, status = Open3.capture3(*command)
      assert_equal 1, status.exitstatus
      assert_equal "error", JSON.parse(output).dig("variants", "baseline", "status")
      assert_empty JSON.parse(output).fetch("savings")
    end
  end
end
