# frozen_string_literal: true

require "json"
require "objspace"
require "tempfile"

count_hints = ARGV.first == "--count-hints"
ARGV.shift if count_hints
abort "Usage: ruby rotation.rb [--count-hints] COVERAGE_JSON" unless ARGV.one?
abort "Use CRuby 4.x" if RUBY_ENGINE != "ruby" || !RUBY_VERSION.start_with?("4.")
require File.expand_path("config/environment")

def rotation(client, entries)
  entries.each do |entry|
    response = client.get(entry.fetch("path"), "HTTP_HOST" => entry.fetch("host"), "HTTPS" => "on")
    raise "Status changed" if response.status != entry.fetch("expected_status")
    raise "Content changed" unless response.body.include?(entry.fetch("body_contains"))
    raise "Redirect changed" if entry.key?("location") && response["Location"] != entry["location"]
  end
end

def census(files, io)
  totals = Hash.new { |hash, name| hash[name] = { objects: 0, shallow_bytes: 0 } }
  io.rewind
  io.each_line do |line|
    row = JSON.parse(line)
    next unless row.key?("generation")
    path = files[row["file"]]
    next unless path

    site = "#{path}:#{row["line"]}"
    totals[site][:objects] += 1
    totals[site][:shallow_bytes] += row.fetch("memsize", 0)
  end
  totals.sort_by { |_, counts| -counts[:shallow_bytes] }.to_h
end

entries = JSON.parse(File.read(ARGV.first)).fetch("requests").fetch("paths")
abort "Expected reviewed GET requests" if entries.empty? || entries.any? { |entry| entry.fetch("method") != "GET" }
client = Rack::MockRequest.new(Rails.application)
4.times { rotation(client, entries) }

if count_hints
  template = ActionView::Template
  renders = 0
  hints = 0
  render_trace = TracePoint.new(:call) { renders += 1 }
  hint_trace = TracePoint.new(:return) { hints += 1 }
  render_trace.enable(target: template.instance_method(:render)) do
    hint_trace.enable(target: template.instance_method(:reserve_render_buffer)) do
      rotation(client, entries)
    end
  end
  puts JSON.generate(warmup: 4 * entries.length, measured: entries.length, renders: renders, hints: hints)
  exit
end

# Only source files from these public gems can appear in the report.
files = {}
%w[actionview actionpack activerecord activemodel activesupport].each do |name|
  lib = File.join(Gem.loaded_specs.fetch(name).full_gem_path, "lib", "")
  Dir.glob("#{lib}**/*.rb").each { |path| files[path] = path.delete_prefix(lib) }
end

Tempfile.create(anonymous: true) do |before|
  Tempfile.create(anonymous: true) do |after|
    GC.start(full_mark: true, immediate_sweep: true)
    was_disabled = GC.disable
    begin
      generation = GC.count
      ObjectSpace.trace_object_allocations_start
      begin
        rotation(client, entries)
      ensure
        ObjectSpace.trace_object_allocations_stop
      end
      ObjectSpace.dump_all(output: before, since: generation, shapes: false)
    ensure
      GC.enable unless was_disabled
    end
    GC.start(full_mark: true, immediate_sweep: true)
    ObjectSpace.dump_all(output: after, since: generation, shapes: false)
    puts JSON.generate(
      warmup: 4 * entries.length,
      measured: entries.length,
      before_gc: census(files, before),
      after_gc: census(files, after)
    )
  end
end
