# frozen_string_literal: true

require "digest"
require "json"

abort "Usage: bundle exec ruby fallbacks.rb PREPARED_WORKLOAD_RB" if ARGV.size != 1
load File.expand_path(ARGV.first)

def checkpoint
  GC.start(full_mark: true, immediate_sweep: true)
  {
    rss_kib: Integer(File.read("/proc/self/smaps_rollup")[/^Rss:\s+(\d+)/, 1]),
    lexer_files: $LOADED_FEATURES.count { |path| path.include?("/rouge/lexers/") },
    prism_loaded: $LOADED_FEATURES.any? { |path| path.end_with?("/lib/prism.rb") }
  }
end

after_workload = checkpoint
require "rouge"
started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
html = Rouge.highlight("print(42)\n", "python", "html")
cold_ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1_000
expected = "ec34508c3061e1f7b481ce2728fad9af761a46f89f7d388c586fba6b8167d431"
raise "Cold highlighting changed" if Digest::SHA256.hexdigest(html) != expected
after_cold_lexer = checkpoint

dependencies = ActionView::RenderParser::Default.new("items/show", 'render(partial: "items/card")').render_calls
raise "Template dependencies changed" if dependencies != ["items/_card"]
puts JSON.generate(after_workload: after_workload, after_cold_lexer: after_cold_lexer,
                   after_render_parser: checkpoint, cold_highlight_ms: cold_ms.round(3))
