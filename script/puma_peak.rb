# frozen_string_literal: true

require "fileutils"
require_relative "puma_workload"
require_relative "puma_replacement"

include PumaWorkload

APP = "/tmp/app"
PROFILE = "config/rails_dependency_pruner_profile.json"
SOCKET = "#{APP}/tmp/puma-peak.sock"
EVIDENCE = "/evidence"
CGROUP = "/proc/1/root/sys/fs/cgroup"

def prepare_app
  FileUtils.cp_r("/prepared/.", APP, preserve: true)
  profile = JSON.parse(File.read(File.join(APP, PROFILE)))
  return unless profile.dig("extreme_boot", "precompiled_iseq")

  precompile_bytecode(APP, { "BUNDLE_GEMFILE" => File.join(APP, "Gemfile") })
end

def serve(profile, arm)
  vm_settings = profile.fetch("environment").fetch("ruby_vm_settings", {})
  env = ENV.keys.select { |key| ruby_vm_setting?(key) }.to_h { |key| [key, nil] }
  env.merge!(vm_settings)
  env.merge!(
    "BUNDLE_GEMFILE" => File.join(APP, "Gemfile"),
    "PORT" => PORT.to_s, "PUMA_MAX_PROCESSES" => "2", "RAILS_MAX_THREADS" => "6",
    "RAILS_DEPENDENCY_PRUNER_DISABLE" => arm == "baseline" ? "1" : nil,
    "RAILS_DEPENDENCY_PRUNER_EARLY" => "1", "RAILS_DEPENDENCY_PRUNER_ENABLED" => "1",
    "RAILS_DEPENDENCY_PRUNER_MODE" => "production",
    "RAILS_DEPENDENCY_PRUNER_PROFILE" => PROFILE,
    "RAILS_DEPENDENCY_PRUNER_PROFILE_ID" => profile.fetch("profile_id"),
    "RAILS_DEPENDENCY_PRUNER_EARLY_OUTPUT" => "#{EVIDENCE}/events-%p.json"
  )
  config = "config/puma.rb"
  if arm == "prefork"
    config = "tmp/puma-peak-config.rb"
    File.write(config, <<~'PUMA')
      original = File.expand_path("config/puma.rb")
      instance_eval(File.read(original), original)
      before_fork do
        Process.warmup
        warn "Puma peak verifier ran Process.warmup in PID #{Process.pid}"
      end
    PUMA
  elsif arm == "replace-worker"
    config = "tmp/replace-worker-puma.rb"
    File.write("tmp/replace-worker.ru", <<~'RACK')
      class WorkerIdentity
        def initialize(app)
          @app = app
        end

        def call(env)
          status, headers, body = @app.call(env)
          [status, headers.merge("x-pruner-study-pid" => Process.pid.to_s), body]
        end
      end

      use WorkerIdentity
      run Rack::Builder.parse_file(File.expand_path("config.ru"))
    RACK
    File.write(config, <<~'PUMA')
      original = File.expand_path("config/puma.rb")
      instance_eval(File.read(original), original)
      rackup File.expand_path("tmp/replace-worker.ru")
      if (mode = ENV["PRUNER_MODEL_WARMUP"])
        require "/probe/rails_feature_loading/prefork_models"
        before_fork { PreforkModels.prepare(mode, "/evidence") }
        before_worker_fork { PreforkModels.before_worker_fork("/evidence") }
      end
    PUMA
  elsif arm.start_with?("warm-") && arm != "warm-control"
    config = "tmp/warm-worker-puma.rb"
    env["PRUNER_WARM_WORKER_MODE"] = arm.delete_prefix("warm-")
    env["PRUNER_FIDDLE_PATHS"] = Gem::Specification.find_by_name("fiddle").full_require_paths.join(File::PATH_SEPARATOR)
    File.write("tmp/warm-worker.ru", <<~'RACK')
      use WarmWorkerMemory::Middleware
      run Rack::Builder.parse_file(File.expand_path("config.ru"))
    RACK
    File.write(config, <<~'PUMA')
      original = File.expand_path("config/puma.rb")
      instance_eval(File.read(original), original)
      require "/probe/warm_worker_memory"
      rackup File.expand_path("tmp/warm-worker.ru")
      before_worker_boot { WarmWorkerMemory.start! }
    PUMA
  elsif arm.start_with?("trace-")
    config = "tmp/worker-memory-puma.rb"
    env["PRUNER_WORKER_TRACE"] = arm
    env["PRUNER_FIDDLE_PATHS"] = Gem::Specification.find_by_name("fiddle").full_require_paths.join(File::PATH_SEPARATOR)
    File.write("tmp/worker-memory.ru", <<~'RACK')
      run WorkerMemory::Middleware.new(Rack::Builder.parse_file(File.expand_path("config.ru")))
    RACK
    File.write(config, <<~'PUMA')
      original = File.expand_path("config/puma.rb")
      instance_eval(File.read(original), original)
      require "/probe/worker_memory"
      rackup File.expand_path("tmp/worker-memory.ru")
      before_worker_boot { WorkerMemory.start! }
    PUMA
  end
  $stdout.reopen("#{EVIDENCE}/puma.log", "w")
  $stderr.reopen($stdout)
  sleep 0.01 until File.exist?("#{EVIDENCE}/start")
  File.write("#{EVIDENCE}/started", monotonic.to_s)
  exec(
    env, "bundle", "exec", "puma", "-C", config,
    "--control-url", "unix://#{SOCKET}", "--control-token", ENV.fetch("CONTROL_TOKEN")
  )
end

def cgroup_pids(directory)
  File.readlines(File.join(directory, "cgroup.procs"), chomp: true).map { |pid| Integer(pid) }.sort
end

def verify_isolation!
  peak_available = File.readable?(File.join(CGROUP, "memory.peak"))
  raise "The Docker host must expose the server's cgroup v2 memory.peak" unless peak_available
  client_pids = cgroup_pids("/sys/fs/cgroup")
  own_cgroup = client_pids.include?(Process.pid) && !client_pids.include?(1)
  if !own_cgroup || cgroup_pids(CGROUP) != [1]
    raise "The observer and Puma must have separate cgroups and share the server PID namespace"
  end
end

def verified_ruby_build(environment, arm)
  log = File.read("#{EVIDENCE}/puma.log")
  raise "Puma did not preload the app" unless log.include?("Preloading application")
  ruby_build = log[/Ruby version: (.+)/, 1]
  raise "Puma did not report its Ruby build" unless ruby_build
  yjit = ruby_build.split.include?("+YJIT")
  if environment.key?("startup_yjit_enabled") && yjit != environment.fetch("startup_yjit_enabled")
    raise "Puma YJIT differs from the profile"
  end
  warmup_ran = log.include?("Puma peak verifier ran Process.warmup in PID 1")
  raise "Unexpected pre-fork warmup configuration" if warmup_ran != (arm == "prefork")
  ruby_build
end

def observe(profile, arm, rounds)
  token = ENV.fetch("CONTROL_TOKEN")
  environment = profile.fetch("environment")
  vm_settings = environment.fetch("ruby_vm_settings", {})
  entries = JSON.parse(File.read("tmp/coverage.json")).fetch("requests").fetch("paths")
  if entries.empty? || entries.any? { |entry| entry.fetch("method") != "GET" }
    raise "The workload needs reviewed GET requests"
  end

  verify_isolation!
  File.write("#{EVIDENCE}/start", "")
  workers = wait_for_workers(SOCKET, token: token)
  ready_ms = (monotonic - Float(File.read("#{EVIDENCE}/started"))) * 1000
  server_pids = [1, *workers.map { |worker| worker.fetch("pid") }].sort
  raise "Unexpected server processes at readiness" if cgroup_pids(CGROUP) != server_pids
  ruby_build = verified_ruby_build(environment, arm)
  ready_memory = process_memory(1, workers, vm_settings)
  tracing = arm.start_with?("trace-")
  if tracing || arm.start_with?("warm-")
    responses = [request(entries.first)]
    rounds.times { entries.each { |entry| responses << request(entry) } }
    traffic = {total_requests: responses.size, routes: response_signatures(responses)}
  else
    traffic = exercise_requests(entries, rounds: rounds)
  end
  workers = wait_for_workers(SOCKET, token: token, requests: traffic.fetch(:total_requests))
  if tracing
    workers.each do |worker|
      pid = worker.fetch("pid")
      phases = File.readlines("#{EVIDENCE}/worker-#{pid}.jsonl").map { |line| JSON.parse(line).fetch("phase") }
      expected = %w[forked before_first first covered repeated]
      expected << "after_gc" if arm == "trace-retained"
      raise "Worker #{pid} missed a checkpoint; increase --rounds" if phases != expected
    end
  end
  if arm.start_with?("warm-")
    workers.each do |worker|
      total = worker.dig("last_status", "requests_count")
      raise "Worker received fewer than 2048 requests; increase --rounds" if total < 2048
      next if arm == "warm-control"

      pid = worker.fetch("pid")
      samples = File.readlines("#{EVIDENCE}/worker-#{pid}.jsonl").map { |line| JSON.parse(line) }
      natural = %w[warm-memory warm-notifications].include?(arm)
      phases = natural ? ["natural"] : %w[before_gc after_gc]
      expected = [32, 512, 2048].product(phases)
      actual = samples.map { |sample| sample.values_at("requests", "phase") }
      raise "Missing warm worker checkpoint" if actual != expected
      if %w[warm-notifications warm-cohorts].include?(arm)
        raise "Missing Rails activity" if samples.any? { |sample| sample.fetch("activity").empty? }
      end
      if arm.include?("retained")
        start = arm == "warm-retained" ? 32 : 512
        [start, 2048].each do |count|
          raise "Missing private heap at #{count}" unless File.size?("#{EVIDENCE}/worker-#{pid}-#{count}-heap.jsonl")
        end
      end
    end
  end
  raise "Server processes changed during the workload" if cgroup_pids(CGROUP) != server_pids
  if arm == "replace-worker"
    replacement = PumaReplacement::Trial.new(workers, vm_settings, token)
    turnover = replacement.run(entries, rounds)
    raise "Response changed after worker replacement" if turnover.delete(:routes) != traffic.fetch(:routes)
    traffic[:total_requests] += turnover.fetch(:requests)
    workers = turnover.delete(:workers)
    traffic[:replacement] = turnover
  end
  final_memory = process_memory(1, workers, vm_settings)
  peak_bytes = Integer(File.read(File.join(CGROUP, "memory.peak")))
  events = File.readlines(File.join(CGROUP, "memory.events")).to_h do |line|
    name, count = line.split
    [name, Integer(count)]
  end
  if events.fetch("oom").positive? || events.fetch("oom_kill").positive?
    raise "The server cgroup recorded an out-of-memory event"
  end
  routes = traffic.delete(:routes)
  result = traffic.merge(
    arm: arm, ready_ms: ready_ms.round(1), ruby: ruby_build,
    worker_requests: workers.map { |worker| worker.dig("last_status", "requests_count") },
    ready_memory: ready_memory, final_memory: final_memory, server_peak_bytes: peak_bytes,
    server_memory_max: File.read(File.join(CGROUP, "memory.max")).strip, memory_events: events,
    response_digest: Digest::SHA256.hexdigest(JSON.generate(routes.sort))
  )
  File.write("#{EVIDENCE}/metrics.json", JSON.pretty_generate(result))
end

abort "A loopback-only Linux container is required" if Dir.children("/sys/class/net") != ["lo"]
ENV.delete("DATABASE_URL")
Dir.chdir(APP)
if ARGV.first == "prepare"
  prepare_app
  exit
end
profile = JSON.parse(File.read(PROFILE))
abort "Use an approved production profile" unless profile.dig("safety", "production_allowed") == true
arm = ARGV.fetch(1)
case ARGV.fetch(0)
when "serve"
  serve(profile, arm)
when "observe"
  observe(profile, arm, Integer(ARGV.fetch(2)))
else
  abort "Expected prepare, serve or observe"
end
