# frozen_string_literal: true

require "open3"
require "tempfile"

module RailsDependencyPruner
  module Apply
    module UnifiedDiff
      def self.for_file(relative, path, replacement)
        Tempfile.create("rails-dependency-pruner") do |candidate|
          candidate.binmode
          candidate.write(replacement)
          candidate.flush
          output, error, status = Open3.capture3("diff", "-u", path.to_s, candidate.path)
          return "" if status.success?
          raise IOError, "diff failed for #{relative}: #{error}" unless status.exitstatus == 1

          original = path.to_s == File::NULL ? "/dev/null" : "a/#{relative}"
          "--- #{original}\n+++ b/#{relative}\n" + output.lines.drop(2).join
        end
      end
    end
  end
end
