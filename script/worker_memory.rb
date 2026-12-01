# frozen_string_literal: true

# Loaded only by the diagnostic Puma configuration in a loopback-only rehearsal.
ENV.fetch("PRUNER_FIDDLE_PATHS").split(File::PATH_SEPARATOR).each do |path|
  $LOAD_PATH << path unless $LOAD_PATH.include?(path)
end
require "fiddle"
require "json"
require "objspace"
require "rack/body_proxy"
require "set"

module WorkerMemory
  class Allocator
    TYPES = [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_SIZE_T].freeze

    def initialize
      symbol = Fiddle::Handle::DEFAULT["mallctl"]
      @control = Fiddle::Function.new(symbol, TYPES, Fiddle::TYPE_INT)
    rescue Fiddle::DLError
      @control = nil
    end

    def snapshot
      return if @control.nil?

      epoch = [1].pack("Q")
      check(@control.call("epoch", 0, 0, epoch, epoch.bytesize))
      %w[allocated active resident metadata].to_h do |name|
        value = [0].pack("J")
        length = [value.bytesize].pack("J")
        check(@control.call("stats.#{name}", value, length, 0, 0))
        [name, value.unpack1("J")]
      end
    end

    private

    def check(code)
      raise SystemCallError.new("jemalloc mallctl", code) unless code.zero?
    end
  end

  class Recorder
    def initialize
      entries = JSON.parse(File.read("tmp/coverage.json")).fetch("requests").fetch("paths")
      @targets = entries.map { |entry| [entry.fetch("host"), entry.fetch("path")] }.to_set
      @seen = Set.new
      @requests = 0
      @app_prefix = Dir.pwd + "/"
      @previous_features = $LOADED_FEATURES.dup
      @allocator = Allocator.new
      @lock = Mutex.new
      @stem = "/evidence/worker-#{Process.pid}"
      @retain = ENV.fetch("PRUNER_WORKER_TRACE") == "trace-retained"
      record("forked")
    end

    def before_request
      @lock.synchronize do
        return if @started
        @started = true
        GC.start(full_mark: true, immediate_sweep: true) if @retain
        record("before_first")
        ObjectSpace.trace_object_allocations_start if @retain
      end
    end

    def completed(target)
      @lock.synchronize do
        return if @done
        raise "Unexpected request in the diagnostic replay" unless @targets.include?(target)
        @requests += 1
        @seen.add(target)
        record("first") if @requests == 1
        if !@covered && @seen.size == @targets.size
          @covered = true
          record("covered")
        end
        return if !@covered || @requests < 4 * @targets.size

        @done = true
        record("repeated")
        write_survivors if @retain
      end
    end

    private

    def write_survivors
      ObjectSpace.trace_object_allocations_stop
      GC.start(full_mark: true, immediate_sweep: true)
      collected = snapshot("after_gc")
      File.open("#{@stem}-heap.tmp", "w", 0o600) do |file|
        ObjectSpace.dump_all(output: file, shapes: false)
      end
      File.rename("#{@stem}-heap.tmp", "#{@stem}-heap.jsonl")
      emit(collected)
    end

    def record(phase)
      emit(snapshot(phase))
    end

    def emit(row)
      File.open("#{@stem}.jsonl", "a", 0o600) { |file| file.puts(JSON.generate(row)) }
    end

    def snapshot(phase)
      smaps = File.read("/proc/self/smaps_rollup")
      stats = GC.stat.slice(:heap_live_slots, :total_allocated_objects, :minor_gc_count, :major_gc_count)
      pools = GC.stat_heap.transform_values { |pool| pool.slice(:slot_size, :heap_eden_pages, :heap_live_slots, :heap_free_slots) }
      allocator = @allocator.snapshot
      added = $LOADED_FEATURES - @previous_features
      @previous_features = $LOADED_FEATURES.dup
      {
        phase: phase, requests: @requests, distinct_requests: @seen.size,
        rss_kib: Integer(smaps[/^Rss:\s+(\d+)/, 1]),
        pss_kib: Integer(smaps[/^Pss:\s+(\d+)/, 1]),
        private_dirty_kib: Integer(smaps[/^Private_Dirty:\s+(\d+)/, 1]),
        gc: stats, pools: pools, jemalloc_bytes: allocator,
        new_features: added.map { |path| feature_owner(path) }.tally
      }
    end

    def feature_owner(path)
      gem = path[%r{/gems/([^/]+)-\d[^/]*/}, 1]
      return gem if gem
      return "application" if path.start_with?(@app_prefix)
      "ruby_or_other"
    end
  end

  class Middleware
    def initialize(app)
      @app = app
    end

    def call(env)
      recorder = WorkerMemory.recorder
      recorder.before_request
      target = [env.fetch("HTTP_HOST"), Rack::Request.new(env).fullpath]
      status, headers, body = @app.call(env)
      [status, headers, Rack::BodyProxy.new(body) { recorder.completed(target) }]
    end
  end

  class << self
    attr_reader :recorder

    def start!
      @recorder = Recorder.new
    end
  end
end
