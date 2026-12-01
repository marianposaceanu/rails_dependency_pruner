# frozen_string_literal: true

require "rack/mock"

module RailsDependencyPruner
  module Runtime
    class RequestWorkload
      def initialize(app)
        @client = Rack::MockRequest.new(app)
      end

      def call(entry)
        method = entry.fetch("method", "GET").upcase
        method = "GET" if method == "ANY"
        path = entry.fetch("path")
        expected = entry["expected_status"]
        result = entry.slice("host", "expected_status").merge("method" => method, "path" => path)
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        begin
          response = @client.request(method, path, "HTTP_HOST" => entry.fetch("host", "example.org"), "HTTPS" => "on")
          result["status"] = response.status
          result["bytes"] = response.body.bytesize
          result["location"] = response["Location"] if response["Location"]
          status_matches = expected ? response.status == expected : response.status.between?(200, 399)
          if !status_matches
            result["error"] = "Unexpected HTTP #{response.status}"
          elsif entry.key?("body_contains") && !response.body.include?(entry.fetch("body_contains"))
            result["error"] = "Response body did not include the reviewed text"
          elsif entry.key?("location") && response["Location"] != entry.fetch("location")
            result["error"] = "Redirect did not match the reviewed location"
          end
        rescue StandardError => error
          result["error"] = error.class.name
          result["message"] = error.message
        end
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
        result.merge("duration_ms" => (elapsed * 1000).round(3))
      end
    end
  end
end
