# frozen_string_literal: true

require "digest"
require "fileutils"

abort "Usage: ruby build.rb PRISTINE_ACTIONVIEW_GEM_DIR EMPTY_OVERLAY" if ARGV.size != 2
abort "Use CRuby 4.x" if RUBY_ENGINE != "ruby" || !RUBY_VERSION.start_with?("4.")
gem_dir, output = ARGV.map { |arg| File.expand_path(arg) }
relative = "lib/action_view/template.rb"
source = File.join(gem_dir, relative)
expected = "defe875aa54871a597eb37c846636cce70ba782d61bb39cd8e5332acbda0a3c6"
abort "Expected the pristine Action View 8.1.4.1 template" if Digest::SHA256.file(source).hexdigest != expected

FileUtils.mkdir_p(output)
abort "Expected an empty overlay directory" unless Dir.empty?(output)
destination = File.join(output, relative)
FileUtils.mkdir_p(File.dirname(destination))
FileUtils.cp(source, destination)
patch = File.join(__dir__, "rails-8.1.4.1.patch")
system("patch", "-s", "-p1", "-i", patch, chdir: output, exception: true)
