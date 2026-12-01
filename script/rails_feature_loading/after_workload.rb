# frozen_string_literal: true

require "digest"
require "json"
require "stringio"

abort "Usage: ruby after_workload.rb PREPARED_WORKLOAD" unless ARGV.one?
load File.expand_path(ARGV.fetch(0))

def sqlite_checkpoint
  GC.start(full_mark: true, immediate_sweep: true)
  files = $LOADED_FEATURES.filter_map do |path|
    path[%r{/active_record/connection_adapters/((?:abstract|sqlite3)/(?:schema_(?:creation|definitions|dumper)|explain_pretty_printer))\.rb\z}, 1]
  end
  {
    rss_kib: Integer(File.read("/proc/self/smaps_rollup")[/^Rss:\s+(\d+)/, 1]),
    helper_files: files.sort
  }
end

before = sqlite_checkpoint
schema = StringIO.new
started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
ActiveRecord::SchemaDumper.dump(ActiveRecord::Base.connection_pool, schema)
dump_ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1_000
raise "Incomplete schema dump" if schema.string.include?("Could not dump table") || !schema.string.include?("create_table")

puts JSON.generate(
  before_dump: before,
  after_dump: sqlite_checkpoint,
  dump_ms: dump_ms.round(3),
  schema_sha256: Digest::SHA256.hexdigest(schema.string)
)
