# frozen_string_literal: true

require "action_dispatch"
require "action_view"
require "digest"
require "json"
require "objspace"
require "rails"

abort "Use CRuby 4.x" if RUBY_ENGINE != "ruby" || !RUBY_VERSION.start_with?("4.")
abort "Use Rails 8.1.4.1" if Rails.version != "8.1.4.1"

def snapshot
  GC.start(full_mark: true, immediate_sweep: true)
  slots = GC.stat(:heap_live_slots)
  bytes = ObjectSpace.count_objects_size.fetch(:TOTAL)
  rss_kib = Integer(IO.popen(["ps", "-o", "rss=", "-p", Process.pid.to_s], &:read).strip)
  { live_slots: slots, shallow_bytes: bytes, rss_kib: rss_kib }
end

results = []
case ARGV.fetch(0)
when "date"
  require "action_view/helpers"
  deferred = !!ActionView::Helpers.autoload?(:DateTimeSelector)
  before = snapshot
  helpers = Object.new.extend(ActionView::Helpers::DateHelper)
  day = Date.new(2025, 2, 14)
  results << helpers.select_year(day, start_year: 2024, end_year: 2026)
  results << helpers.select_month(day, use_month_numbers: true)
  results << helpers.select_day(day, use_two_digit_numbers: true)
  results << helpers.select_hour(15, ampm: true)
  results << helpers.select_minute(25, minute_step: 5)
  results << helpers.select_second(10, include_blank: true)
  results << ActionView::Helpers::DateTimeSelector::POSITION
  raise "Year selection changed" unless results.first.include?('value="2025" selected="selected"')
when "inspector"
  require "action_dispatch/middleware/debug_exceptions"
  app = ActionDispatch::DebugExceptions.new(->(_) { [200, {}, ["ok"]] })
  raise "Ordinary response changed" unless app.call({}) == [200, {}, ["ok"]]
  deferred = !!ActionDispatch::Routing.autoload?(:RoutesInspector)
  before = snapshot
  routes = ActionDispatch::Routing::RouteSet.new
  routes.draw { get "items/:id", to: "items#show", as: :item }
  inspector = ActionDispatch::Routing::RoutesInspector.new(routes.routes)
  formatter = ActionDispatch::Routing::ConsoleFormatter
  results << inspector.format(formatter::Sheet.new)
  results << inspector.format(formatter::Expanded.new)
  results << ActionDispatch::Routing::RouteWrapper.new(routes.routes.first).name
  results << ActionDispatch::Routing::HtmlTableFormatter.name
  raise "Route listing changed" unless results.first.include?("items#show")
else
  abort "Expected date or inspector"
end

puts JSON.generate(
  before: before,
  after: snapshot,
  deferred_at_boot: deferred,
  checks: results.size,
  digest: Digest::SHA256.hexdigest(JSON.generate(results))
)
