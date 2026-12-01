# frozen_string_literal: true

require_relative "worker_memory"

module WarmWorkerMemory
  CHECKPOINTS = [32, 512, 2048].freeze

  class Recorder
    def initialize(mode)
      @mode = mode
      @start_trace = { "retained" => 32, "late-retained" => 512 }[mode]
      @force_gc = @start_trace || %w[gc cohorts].include?(mode)
      @activity = %w[notifications cohorts].include?(mode)
      require_relative "rails_warm_activity" if @activity
      @stem = "/evidence/worker-#{Process.pid}"
      @allocator = WorkerMemory::Allocator.new
      @lock = Mutex.new
      @requests = 0
    end

    def completed
      @lock.synchronize do
        @requests += 1
        return unless CHECKPOINTS.include?(@requests)

        if @activity && @requests == CHECKPOINTS.first
          RailsWarmActivity.start!(cohorts: @mode == "cohorts")
        end
        finish = @requests == CHECKPOINTS.last
        ObjectSpace.trace_object_allocations_stop if @start_trace && finish
        RailsWarmActivity.stop! if @activity && finish

        if @force_gc
          record("before_gc")
          GC.start(full_mark: true, immediate_sweep: true)
          record("after_gc")
        else
          record("natural")
        end

        if @start_trace == @requests
          dump_heap
          ObjectSpace.trace_object_allocations_start
        elsif @start_trace && finish
          dump_heap
          ObjectSpace.trace_object_allocations_clear
        end
      end
    end

    private

    def record(phase)
      smaps = File.read("/proc/self/smaps_rollup")
      memory = %w[Rss Pss Private_Dirty Private_Clean Shared_Dirty Shared_Clean Anonymous Pss_Anon Pss_File].to_h do |name|
        [name, Integer(smaps[/^#{name}:\s+(\d+)/, 1])]
      end
      gc = GC.stat.slice(:heap_live_slots, :heap_free_slots, :heap_allocated_pages, :minor_gc_count,
                         :major_gc_count, :total_allocated_objects, :total_freed_objects)
      pools = GC.stat_heap.transform_values { |pool| pool.slice(:slot_size, :heap_eden_pages, :heap_live_slots, :heap_free_slots) }
      row = {
        pid: Process.pid, requests: @requests, phase: phase, smaps_kib: memory, gc: gc,
        pools: pools, jemalloc_bytes: @allocator.snapshot, features: $LOADED_FEATURES.size
      }
      row[:activity] = RailsWarmActivity.snapshot if @activity
      File.open("#{@stem}.jsonl", "a", 0o600) { |io| io.puts(JSON.generate(row)) }
    end

    def dump_heap
      path = "#{@stem}-#{@requests}-heap"
      File.open("#{path}.tmp", "w", 0o600) { |io| ObjectSpace.dump_all(output: io, shapes: false) }
      File.rename("#{path}.tmp", "#{path}.jsonl")
    end
  end

  class Middleware
    def initialize(app)
      @app = app
    end

    def call(env)
      status, headers, body = @app.call(env)
      [status, headers, Rack::BodyProxy.new(body) { WarmWorkerMemory.recorder.completed }]
    end
  end

  class << self
    attr_reader :recorder

    def start!
      @recorder = Recorder.new(ENV.fetch("PRUNER_WARM_WORKER_MODE"))
    end
  end
end
