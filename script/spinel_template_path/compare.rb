# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "tmpdir"

# Run inside the release image. /prepared holds the output application's files.
SOURCE = "/prepared"
PROFILE = "config/rails_dependency_pruner_profile.json"
PROBE = File.expand_path("probe.rb", __dir__)
ORDERS = [
  %w[ordinary approved native control], %w[approved control ordinary native],
  %w[control native approved ordinary], %w[native ordinary control approved]
].freeze

def run_workload(app, output, label, arm, base_env, extension)
  log = File.join(output, "#{label}.log")
  events = File.join(output, "#{label}-events.json")
  env = base_env.merge(
    "RAILS_DEPENDENCY_PRUNER_DISABLE" => arm == "ordinary" ? "1" : nil,
    "RAILS_DEPENDENCY_PRUNER_EARLY_OUTPUT" => events,
    "SPINEL_STUDY_ARM" => arm, "SPINEL_STUDY_EXTENSION" => extension,
    "SPINEL_STUDY_COUNTS" => File.join(output, "call-counts.json")
  )
  hook = %w[control native audit].include?(arm) ? ["-r", PROBE] : []
  ok = system(
    env, "bundle", "exec", "ruby", *hook, "tmp/pruner_workload.rb",
    chdir: app, out: log, err: [:child, :out]
  )
  raise "The workload failed. See #{log}" unless ok
  result = JSON.parse(File.readlines(log).last)
  if arm != "ordinary"
    summary = JSON.parse(File.read(events))
    expected_profile = env.fetch("RAILS_DEPENDENCY_PRUNER_PROFILE_ID")
    raise "Wrong pinned profile" if summary.fetch("profile_id") != expected_profile
    raise "Wrong runtime mode" if summary.fetch("mode") != "production"
    raise "Unexpected runtime event" if summary.fetch("unexpected_events_count") != 0
  end
  result
end

abort "Usage: ruby compare.rb EXTENSION EVIDENCE_DIR [GROUPS]" unless (2..3).cover?(ARGV.size)
linux_ruby4 = RUBY_ENGINE == "ruby" && RUBY_VERSION.start_with?("4.") && RUBY_PLATFORM.include?("linux")
abort "Run inside the Linux CRuby 4 release image" unless linux_ruby4
abort "The release workload requires a loopback-only container" unless Dir.children("/sys/class/net") == ["lo"]
extension = File.realpath(ARGV.fetch(0))
output = File.expand_path(ARGV.fetch(1))
groups = Integer(ARGV.fetch(2, "8"))
abort "Expected a positive group count" if groups < 1
FileUtils.mkdir_p(output)
abort "Use an empty evidence directory" unless Dir.empty?(output)
profile = JSON.parse(File.read(File.join(SOURCE, PROFILE)))
abort "Use the approved rehearsal application" unless profile.dig("safety", "production_allowed") == true

Dir.mktmpdir("spinel-rss-") do |dir|
  app = File.join(dir, "app")
  seed = File.join(dir, "seed")
  FileUtils.cp_r(SOURCE, app, preserve: true)
  vm_keys = ENV.keys.select { |key| key.start_with?("RUBY_GC_", "RUBY_YJIT_") }
  env = vm_keys.to_h { |key| [key, nil] }
  env.merge!(profile.fetch("environment").fetch("ruby_vm_settings", {}))
  env.merge!(
    "DATABASE_URL" => nil,
    "BUNDLE_GEMFILE" => File.join(app, "Gemfile"),
    "PRUNER_WORKLOAD_COVERAGE" => "tmp/coverage.json",
    "PRUNER_WORKLOAD_ROUNDS" => "10",
    "RAILS_DEPENDENCY_PRUNER_EARLY" => "1",
    "RAILS_DEPENDENCY_PRUNER_MODE" => "production",
    "RAILS_DEPENDENCY_PRUNER_PROFILE" => PROFILE,
    "RAILS_DEPENDENCY_PRUNER_PROFILE_ID" => profile.fetch("profile_id")
  )
  parity_log = File.join(output, "parity.log")
  system(
    env, "bundle", "exec", "ruby", PROBE, extension,
    chdir: app, out: parity_log, err: [:child, :out], exception: true
  )
  if profile.dig("extreme_boot", "precompiled_iseq")
    system(
      env, "bundle", "exec", "bootsnap", "--cache-dir", "vendor/pruner-cache",
      "precompile", "-j", "0", "--no-yaml", "--gemfile", "app", "config", "lib",
      chdir: app, exception: true
    )
  end
  FileUtils.cp_r(app, seed, preserve: true)
  audit = run_workload(app, output, "audit", "audit", env, extension)
  counts = JSON.parse(File.read(File.join(output, "call-counts.json")))
  abort "The compiled method received no calls in this workload" if counts.fetch("compiled").zero?
  FileUtils.remove_entry(app)
  samples = []
  groups.times do |index|
    ORDERS.fetch(index % ORDERS.size).each do |arm|
      label = "#{index + 1}-#{arm}"
      FileUtils.cp_r(seed, app, preserve: true)
      run = run_workload(app, output, label, arm, env, extension)
      if run.fetch("request_count") != audit.fetch("request_count")
        raise "Workload request count changed"
      end
      before = run.fetch("phases").fetch("before_boot")
      after = run.fetch("phases").fetch("after_gc")
      samples << {
        group: index + 1, arm: arm, requests: run.fetch("request_count"), rss_kib: after.fetch("rss_kib"),
        allocated: after.fetch("allocated_objects") - before.fetch("allocated_objects"),
        gc_ms: after.fetch("gc_time_ms") - before.fetch("gc_time_ms")
      }
      puts "#{label}  #{run.fetch('request_count')} requests  #{after.fetch('rss_kib')} KiB RSS"
      FileUtils.remove_entry(app)
    end
  end
  report = {
    profile_id: profile.fetch("profile_id"),
    ruby: RUBY_DESCRIPTION,
    rails: profile.fetch("environment").fetch("rails_version"),
    extension_sha256: Digest::SHA256.file(extension).hexdigest,
    call_counts: counts,
    samples: samples
  }
  File.write(File.join(output, "comparison.json"), JSON.pretty_generate(report) + "\n")
end
