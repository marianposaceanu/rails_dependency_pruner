# frozen_string_literal: true

require "fileutils"
require "rbconfig"
require "shellwords"
require "tmpdir"
require_relative "source"

abort "Usage: ruby build.rb SPINEL_TREE TEMPLATE_PATH_RB OUTPUT_DIRECTORY" if ARGV.size != 3
linux_ruby4 = RUBY_ENGINE == "ruby" && RUBY_VERSION.start_with?("4.") && RUBY_PLATFORM.include?("linux")
abort "Build with the deployment's Linux CRuby 4.x" unless linux_ruby4

spinel, source, output = ARGV.map { |path| File.expand_path(path) }
body = SpinelTemplatePathSource.read(source)

Dir.mktmpdir("spinel-template-path-") do |dir|
  File.write(File.join(dir, "kernel.rb"), <<~KERNEL)
    module SpinelTemplatePath
    #{body}
    end

    if __FILE__ == $0
      SpinelTemplatePath.virtual("card", "items", true)
      SpinelTemplatePath.virtual("index", "", false)
    end
  KERNEL
  system(
    File.join(spinel, "bin/spinel"), "kernel.rb", "-c", "--no-line-map",
    "--ext", "cruby", "--ext-init", "spinel_template_path_init",
    "--ext-entry", "SpinelTemplatePath.virtual", "-o", "spinel_template_path.c",
    chdir: dir, exception: true
  )
  File.write(File.join(dir, "exports.map"), "{ global: Init_spinel_template_path; local: *; };\n")
  runtime = File.join(spinel, "lib")
  config = RbConfig::CONFIG
  system(
    *Shellwords.split(config.fetch("CC")), "-fPIC", "-O2", "-shared",
    "-Wl,-Bsymbolic", "-Wl,--version-script=exports.map", "-Wl,--gc-sections",
    "-I#{config.fetch('rubyhdrdir')}", "-I#{config.fetch('rubyarchhdrdir')}", "-I#{runtime}",
    "spinel_template_path.c", "spinel_template_path_ext.c",
    File.join(runtime, "libspinel_rt_pic.a"), "-lm", "-o", "spinel_template_path.so",
    chdir: dir, exception: true
  )
  FileUtils.mkdir_p(output)
  FileUtils.cp(File.join(dir, "spinel_template_path.so"), output)
end
