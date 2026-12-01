# frozen_string_literal: true

module PumaReplacement
  class Trial
    include PumaWorkload

    def initialize(workers, vm_settings, token)
      @workers = workers.sort_by { |worker| worker.fetch("index") }
      @retired_pid, @survivor_pid = @workers.map { |worker| worker.fetch("pid") }
      @vm_settings = vm_settings
      @token = token
      @counts = Hash.new(0)
      @lock = Mutex.new
    end

    def run(entries, rounds)
      before = process_memory(1, @workers, @vm_settings)
      previous_peak = Integer(File.read(File.join(CGROUP, "memory.peak")))
      started = monotonic
      rows = traffic(entries, rounds) { |response| completed(response) }
      elapsed = monotonic - started
      sampled = stop_sampling
      fresh = @counts.keys - [@retired_pid, @survivor_pid]
      raise "Expected one new worker to serve requests; increase --rounds" if fresh.size != 1
      survivor_count = @workers.last.dig("last_status", "requests_count") + @counts.fetch(@survivor_pid)
      fresh_count = @counts.fetch(fresh.first)
      workers = wait_for_workers(SOCKET, token: @token, requests: survivor_count + fresh_count)
      actual = workers.to_h { |worker| [worker.fetch("pid"), worker.dig("last_status", "requests_count")] }
      expected = { @survivor_pid => survivor_count, fresh.first => fresh_count }
      raise "Worker generations or request accounting changed" if actual != expected
      raise "Unexpected server process after replacement" if cgroup_pids(CGROUP) != [1, *expected.keys].sort

      {
        retired_pid: @retired_pid,
        survivor_pid: @survivor_pid,
        replacement_pid: fresh.first,
        first_replacement_response_ms: ((@first_replacement - @signaled) * 1000).round(2),
        requests_by_pid: @counts,
        requests: rows.size,
        elapsed_seconds: elapsed.round(3),
        latency_ms: percentiles(rows.map { |row| row[1] }),
        before_memory: before,
        peak_before_replacement_bytes: previous_peak,
        turnover_samples: sampled,
        workers: workers,
        routes: response_signatures(rows)
      }
    ensure
      stop_sampling if @sampler
    end

    private

    def start_sampling
      # PID 1 is the master. Sample process count and current charges during traffic.
      @sampling = true
      @sampler = Thread.new do
        counts = Hash.new(0)
        highest = 0
        while @sampling
          counts[cgroup_pids(CGROUP).size] += 1
          current = Integer(File.read(File.join(CGROUP, "memory.current")))
          highest = current if current > highest
          sleep 0.02
        end
        { process_counts: counts, max_current_bytes: highest }
      end
    end

    def stop_sampling
      @sampling = false
      result = @sampler.value
      @sampler = nil
      result
    end

    def completed(response)
      pid = Integer(response.fetch("x-pruner-study-pid"))
      @lock.synchronize do
        @counts[pid] += 1
        if @signaled.nil?
          start_sampling
          @signaled = monotonic
          Process.kill("TERM", @retired_pid)
        elsif pid != @retired_pid && pid != @survivor_pid
          @first_replacement ||= monotonic
        end
      end
    end
  end
end
