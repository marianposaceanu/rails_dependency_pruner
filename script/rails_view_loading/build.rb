# frozen_string_literal: true

require "digest"
require "fileutils"

if ARGV.size != 3
  abort "Usage: ruby build.rb date|inspector PRISTINE_GEM_DIR EMPTY_OVERLAY_DIR"
end
abort "Use CRuby 4.x" if RUBY_ENGINE != "ruby" || !RUBY_VERSION.start_with?("4.")
mode, gem_dir, output = ARGV

def read_pinned(gem_dir, file, digest)
  source = File.binread(File.join(gem_dir, file))
  raise "Expected pristine Rails 8.1.4.1 #{file}" if Digest::SHA256.hexdigest(source) != digest
  source
end

files = {}
case mode
when "date"
  file = "lib/action_view/helpers/date_helper.rb"
  selector_file = "lib/action_view/helpers/date_time_selector.rb"
  source = read_pinned(gem_dir, file, "2f32bbf7ee7de9f53b0f707bcf6a970fd2e42999dafc69a8591d68d4f51fce15")
  start = source.index("    class DateTimeSelector #")
  finish = source.index("    class FormBuilder\n", start)
  files[selector_file] = "# frozen_string_literal: true\n\nmodule ActionView\n  module Helpers\n" +
    source[start...finish].rstrip + "\n  end\nend\n"
  files[file] = source[...start] +
    "    autoload :DateTimeSelector, \"action_view/helpers/date_time_selector\"\n\n" +
    source[finish..]
when "inspector"
  file = "lib/action_dispatch/middleware/debug_exceptions.rb"
  source = read_pinned(gem_dir, file, "06af0ac340f01cf8614e7c88e344caa27a9d4f6021d6952159711ac9778407b2")
  loaders = <<~RUBY_SOURCE
    module ActionDispatch
      module Routing
        autoload :RouteWrapper, "action_dispatch/routing/inspector"
        autoload :RoutesInspector, "action_dispatch/routing/inspector"
        autoload :ConsoleFormatter, "action_dispatch/routing/inspector"
        autoload :HtmlTableFormatter, "action_dispatch/routing/inspector"
      end

  RUBY_SOURCE
  source = source.sub(%(require "action_dispatch/routing/inspector"\n), "")
  files[file] = source.sub("module ActionDispatch\n", loaders)
else
  abort "Expected date or inspector"
end

FileUtils.mkdir_p(output)
abort "Expected empty output directory" unless Dir.empty?(output)
files.each do |relative, source|
  destination = File.join(output, relative)
  FileUtils.mkdir_p(File.dirname(destination))
  File.binwrite(destination, source)
end
