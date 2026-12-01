# frozen_string_literal: true

# Run only against the disposable SQLite databases created by verify_mp_com_redux.
require "json"
def resident_kib
  if File.file?("/proc/self/status")
    value = File.read("/proc/self/status")[/^VmRSS:\s+(\d+)/, 1]
  else
    value = IO.popen(["ps", "-o", "rss=", "-p", Process.pid.to_s], &:read)
  end
  Integer(value)
end

def checkpoint
  stats = GC.stat
  {
    rss_kib: resident_kib,
    allocated_objects: stats.fetch(:total_allocated_objects),
    gc_time_ms: GC.total_time / 1_000_000.0,
    collections: stats.fetch(:count),
    heap_live_slots: stats.fetch(:heap_live_slots),
  }
end

started = checkpoint
require File.expand_path("config/environment")
phases = { before_boot: started, boot: checkpoint }
require "rack/mock"
require "nokogiri"

database = ActiveRecord::Base.connection_db_config.database
abort "Disposable database required" unless database == "tmp/pruner-primary.sqlite3"
article_title = "Dependency pruner sample"
password = "local-workload-only"
if ARGV.first == "seed"
  load Rails.root.join("db/schema.rb")
  Article.insert!({
    title: article_title,
    slug: "pruner-sample",
    publish_date: Date.new(2010, 5, 6),
    draft: false,
    content: "A local article.\n\n```ruby\nputs :example\n```",
  })
  User.create!(username: "sample", password: password)
  exit
end

boot_eager_load = Rails.application.config.eager_load
start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
coverage = JSON.parse(File.read(ENV.fetch("PRUNER_WORKLOAD_COVERAGE")))
request = Rack::MockRequest.new(Rails.application)
checked = 0
Integer(ENV.fetch("PRUNER_WORKLOAD_ROUNDS", "1")).times do
  coverage.fetch("requests").fetch("paths").each do |entry|
    path = entry.fetch("path")
    host = entry.fetch("host")
    response = request.get(path, "HTTP_HOST" => host, "HTTPS" => "on")
    abort "Wrong status for #{host}#{path}: #{response.status}" unless response.status == entry.fetch("expected_status")
    abort "Wrong content for #{host}#{path}" unless response.body.include?(entry.fetch("body_contains"))
    if entry.key?("location") && response["location"] != entry.fetch("location")
      abort "Wrong redirect for #{host}#{path}"
    end
    checked += 1
  end
end

phases[:routes] = checkpoint

# Exercise authenticated CMS routing, CSRF, bcrypt and rendering.
session = ActionDispatch::Integration::Session.new(Rails.application)
session.host! "cms.marianposaceanu.com"
session.https!
session.get "/login"
login_form = Nokogiri::HTML(session.response.body)
token = login_form.at_css('input[name="authenticity_token"]')["value"]
session.post "/login", params: { username: "sample", password: password, authenticity_token: token }
abort "CMS sign-in failed: #{session.response.status}" unless session.response.redirect?
session.get "/?tab=published"
abort "CMS returned #{session.response.status}" unless session.response.successful?
abort "CMS cannot render the seeded article" unless session.response.body.include?(article_title)
checked += 3
phases[:cms] = checkpoint

# Empty Cloudflare queue and missing semantic-run id exercise real Active Job dispatch without external I/O.
CloudflareCache::DrainJob.perform_now
SemanticSearch::RebuildJob.perform_now(-1, 0)
phases[:jobs] = checkpoint
require "rake"
Rails.application.load_tasks
tasks = coverage.fetch("rake_tasks").fetch("tasks")
tasks.each { |task| Rake::Task[task] }
%w[cloudflare_cache:invalidate cloudflare_cache:invalidate_all].each { |name| Rake::Task[name].invoke }
phases[:tasks] = checkpoint
elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
GC.start(full_mark: true, immediate_sweep: true)
phases[:after_gc] = checkpoint
puts JSON.generate(
  request_count: checked,
  elapsed_ms: (elapsed * 1000).round(2),
  eager_load: boot_eager_load,
  rss_kib: phases.fetch(:after_gc).fetch(:rss_kib),
  phases: phases,
  loaded_features: $LOADED_FEATURES.length,
  yjit_enabled: RubyVM::YJIT.enabled?,
  cable_engine: Object.const_defined?(:ActionCable) && ActionCable.const_defined?(:Engine),
  text_engine: Object.const_defined?(:ActionText) && ActionText.const_defined?(:Engine),
)
