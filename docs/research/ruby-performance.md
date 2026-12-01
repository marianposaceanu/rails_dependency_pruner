# Where to look for the next Ruby 4 performance improvement

**Warm the Rails route matcher first.** On the approved profile, the first request took about 10 ms and ran zero garbage collections. Preparing the matcher before readiness brought it below 3 ms in a single process. **For fewer allocations and less GC across the process lifetime, target the work repeated on every request.** The route experiment moved most of its allocations into boot.

These experiments used v0.2.1, CRuby 4.0.10, Rails 8.1.4.1 and the same isolated workload as the release rehearsal. The control in the tables below already uses the approved profile, YJIT and the tuned GC settings. The changes were diagnostic experiments outside the release profile. The release rehearsal separately compares ordinary Rails with the approved profile across requests, jobs and tasks. [Release benchmark](../real-app-benchmark.md)

The release series tested these ideas in pinned profiles. [Router warmup and static filenames](reviewed-request-paths.md) · [Prebuilt code cache](precompiled-rails-boot.md) · [Current release rehearsal](release-0.5.0.md)

## 1. Find the cold work, then decide when to do it

In three fresh Linux arm64 boots per variant, ordinary Rails allocated 1,451 objects on the first request. The approved profile allocated 6,188, loaded two additional Active Support files and triggered zero GCs. Across the first eight different requests the approved profile loaded 87 files, versus three for ordinary Rails. Requiring the two Active Support files ahead of time improved median first-request latency by only 1.48 ms in a separate six-process comparison. An empty Rails executor cycle improved it by 1.29 ms.

The stronger lead came from **objects created by code that was already loaded**. In two diagnostic boots, allocation-source tracing found 2,529 enumerable objects attributed to the Journey transition-table builder and another 277 to the transition table at the end of the first request. About 1,000 builder objects and 218 transition-table objects were still enumerable after a full GC. These are source-attributed survivors of the observation interval. They exclude objects already collected and some VM-internal objects. Instrumented timings were excluded.

Rails builds a matcher from the routes and memoizes it. Its router exposes an `eager_load!` that initializes the matcher. The broader route-set method also initializes individual routes and the formatter. That gives us a narrow intervention to compare against both the existing profile and broader preloading. [Rails router](https://raw.githubusercontent.com/rails/rails/v8.1.4.1/actionpack/lib/action_dispatch/journey/router.rb) · [Journey routes](https://raw.githubusercontent.com/rails/rails/v8.1.4.1/actionpack/lib/action_dispatch/journey/routes.rb) · [Route set](https://raw.githubusercontent.com/rails/rails/v8.1.4.1/actionpack/lib/action_dispatch/routing/route_set.rb)

| Single-process median | Current profile | Warm router | Warm whole route set |
| --- | ---: | ---: | ---: |
| Rails initialization including warmup | 733.4 ms | 729.7 ms | 732.7 ms |
| First request | 10.62 ms | **2.92 ms** | 2.61 ms |
| Allocations during first request | 6,186 | **2,106** | 2,054 |
| Warm p95 / p99 | 10.38 / 22.51 ms | 10.16 / 22.52 ms | 10.06 / 19.59 ms |
| RSS after final full GC | 137.32 MiB | 137.55 MiB | 137.56 MiB |
| Live Ruby heap slots after GC | 307,558 | 307,560 | 307,695 |
| Allocations from before Rails initialization through all requests | 726,069 | 726,072 | 728,056 |
| Natural collections / GC time | 16 / 93.47 ms | 16 / 93.79 ms | 16 / 87.89 ms |

Each arm ran in six fresh processes. We ran each permutation of the three arms once, using eight reviewed requests ten times per process. Every status, body assertion and expected redirect passed. Only rounds two through ten contributed to warmed percentiles. With 72 warmed observations per process, the nearest-rank p99 is its slowest request. Small differences in boot, RSS and tail latency need a longer run. The whole-route-set arm cost about 2,000 extra allocations across the process for another 0.31 ms off the first request. [Per-process samples](route-warmup-processes.md)

To repeat the comparison, use a throwaway release copy. Immediately after Rails initializes, call either `Rails.application.routes.router.eager_load!` or `Rails.application.routes.eager_load!` once, or leave the control alone. Use identical Ruby settings, data, request order and image caches. Validate behavior outside the web workload before approving a new profile.

### What changes in a real Puma cluster?

We used the same approved profile in both arms. One extra hook initialized the router in the preloaded master before the workers forked. Each arm booted six times in alternating pairs. Two workers served eight concurrent loopback clients. All 9,996 requests passed the route checks, 9,216 were timed, and all 36 master/worker summaries recorded zero unexpected events. [Per-cluster samples](route-warmup-clusters.md) · [Puma preloading and copy-on-write](https://puma.io/puma/)

| Across a master and two workers | Current profile | Warm router before fork |
| --- | ---: | ---: |
| Time until workers were ready | 1,010 ms | 1,025 ms |
| First HTTP request | 12.41 ms | **3.48 ms** |
| Warm p50 / p95 / p99 | 6.05 / 33.17 / 60.98 ms | 6.43 / 32.86 / 55.94 ms |
| Timed throughput, eight clients | 739 requests/s | 726 requests/s |
| PSS before first request | 196.73 MiB | 197.54 MiB |
| PSS after concurrent traffic | 360.97 MiB | 360.51 MiB |

First-request latency improved in **all six pairs**, by 8.39–10.53 ms. The cluster took about 15 ms longer to become ready and used about 0.81 MiB more at readiness. Warm memory went down in five pairs and up in one. Treat this as a first-request improvement. The data are too variable to promise a material memory or tail-latency win. PSS apportions shared pages, so it is the appropriate sum across a forked cluster. To distinguish heap growth from lost sharing in the next experiment, also capture private dirty pages immediately before fork, at worker readiness, after the first request and after sustained traffic. [Linux process-memory accounting](https://docs.kernel.org/filesystems/proc.html)

For a scratch Puma configuration with preloading active, the experimental hook was:

```ruby
before_fork do
  Rails.application.routes.router.eager_load!
end
```

A release implementation would need an opt-in profile change and fresh approval. Test mounted engines, routes added during initialization, jobs-only boots and rollback on both supported Rails minor versions. The Rails 8.0 source also has the router method; the measured app ran Rails 8.1. [Rails 8.0 router implementation](https://raw.githubusercontent.com/rails/rails/v8.0.0/actionpack/lib/action_dispatch/journey/router.rb)

## 2. Separate code that was parsed, loaded and executed

The later release experiment measured the same app booting with and without a prebuilt Bootsnap cache. [Actual Rails boot and image costs](precompiled-rails-boot.md)

A Prism scan tells the planner what a source file contains. A require trace tells it when a feature loaded. Ruby's one-shot line coverage records which lines executed after coverage started. A file can load at boot and do its expensive work much later, as the route matcher did. Collect boot, first request, warmed traffic and job coverage in separate diagnostic runs. Track first use by file or constant and combine it with static dependencies. Preserve dynamic dispatch, autoloads, registration side effects and unobserved workloads. Missing coverage alone cannot establish that a file is removable. [Ruby 4 Coverage](https://docs.ruby-lang.org/en/4.0/Coverage.html)

Two precedents help decide what to borrow. *Stubbifier* used call graphs and an on-demand fallback for JavaScript, and measured distribution size. Its percentage does not predict Rails RSS. V8's preparser trades eager compilation against work on the first invocation. A Ruby gem can use these ideas to rank **whole-file** deferral or preloading candidates. Method-body rewriting would require preserving Ruby's class-body execution, reflection and VM semantics. [Stubbifier paper](https://arxiv.org/abs/2110.14162) · [V8's lazy parsing implementation](https://v8.dev/blog/preparser)

**Test a compiled-code cache independently of deferral.** In a macOS arm64 microbenchmark, compiling 200 sorted Active Support 8.1.4.1 source files took 16.44 ms versus 5.99 ms to read and deserialize their prebuilt instruction sequences. Ruby allocations fell from 12,691 to 12,117. These are medians of ten fresh CRuby 4.0.10 processes per arm with alternating order and warm filesystem caches. We timed `compile_file` versus `load_from_binary(File.binread(...))` on locally generated bytecode. The loop did not execute the files, run Rails initializers or measure worker memory. [Ruby instruction sequences](https://docs.ruby-lang.org/en/4.0/RubyVM/InstructionSequence.html)

The application experiment would compare ordinary loading, Bootsnap path caching alone, and path plus instruction-sequence caching. Build the cache for the actual deployment Ruby and paths. Measure cold image startup, cache hits after restart, disk footprint and warmed PSS. Restrict bytecode to trusted build artifacts. Separately, caching repeated Prism analysis may speed up `doctor` or `plan`; those commands run outside the production request process. [Bootsnap cache design and precompilation](https://github.com/rails/bootsnap)

## 3. Reduce objects at the allocation site

Jump, Blackburn and McKinley's *Dynamic Object Sampling for Pretenuring* showed how allocation sites can predict lifetime on a JVM, and how profiling overhead can erase gains. Borrow the diagnostic method. Sample allocated call stacks in a disposable process, compare a heap snapshot after full GC, and measure the uninstrumented change. The gem cannot assign individual Ruby objects to collector generations. [ISMM paper](https://doi.org/10.1145/1029873.1029892) · [StackProf allocation sampling](https://github.com/tmm1/stackprof)

On one warmed pass over eight requests, two diagnostic processes found short-lived objects from policy-header construction, inflection and view helpers. In one pass, 156 enumerable objects came from the Rails content-security-policy implementation at the phase boundary. After full GC its file was absent from the returned top sites. This suggests an allocation-rate experiment: precompute invariant directive fragments once, preserve request-dependent nonces and per-response policy logic, and compare headers across requests. Check actual sample counts and time on a long traffic mix before changing Rails or the app. A cache that grows by request key could trade fewer allocations for more retained memory. [Rails policy implementation](https://raw.githubusercontent.com/rails/rails/v8.1.4.1/actionpack/lib/action_dispatch/http/content_security_policy.rb)

## 4. Tune GC using pool pressure and a memory budget

Wang and colleagues describe how CRuby's variable-width allocation, native extensions and off-heap buffers complicate GC design. A count of live objects is useful, but a Ruby slot can have different widths, and reducing slot use need not return pages to the OS. Kirisame and colleagues derive a heap-sizing rule for multiple heaps and evaluate it in V8. The transferable idea is to measure the marginal cost of another MiB relative to GC time across workers. The browser's sizing formula is not a Ruby environment setting. [CRuby practitioner report, ISMM 2025](https://wks.github.io/downloads/pdf/ruby-ismm-2025.pdf) · [Optimal Heap Limits for Reducing Browser Memory Use](https://arxiv.org/abs/2204.10455)

In three further approved processes we sampled `GC.stat_heap` after Rails initialization and again after 80 requests. Of roughly 214,400 median new allocations across those phases, 146,654 used 40-byte slots, 34,900 used 80-byte slots and 30,980 used 160-byte slots. No pool's `force_major_gc_count` increased during those requests. That counter describes one reason for triggering a collection; major collections can still happen for other reasons. At terminal GC the smallest pool had 56,492 free slots. The free slots span heap pages and cannot be counted as reclaimable RSS. The best-supported first target here is short-lived small-object churn. [Ruby 4 GC and per-pool counters](https://docs.ruby-lang.org/en/4.0/GC.html)

In the previous deployment rehearsal, tighter heap growth saved another 6.51 MiB on the candidate and added 22.51 ms of GC and six collections over the full workload. Test one heap parameter at a time around the current configuration, with the same load and worker count. Plot cluster PSS against GC milliseconds per 1,000 requests, CPU per completed request and warmed p99. Keep only configurations that satisfy the deployment memory budget and latency limits. A forced full GC belongs after the natural-work counters are captured. Earlier compaction and whole-process warmup trials gave inconsistent or worse RSS. [Measured heap tradeoff](../real-app-benchmark.md)

## 5. Account for JIT memory on sustained traffic

YJIT's lazy basic-block compilation makes hot paths faster over time and consumes native memory outside Ruby's live-slot counts. The production study by Chevalier-Boisvert and colleagues is a reason to compare steady workloads, warmup and memory together. Ruby 4 exposes a call threshold, a soft memory budget and runtime statistics for generated code and YJIT's own allocations. Capture the effective startup and post-initialization YJIT settings. Compare the **same profile** at default settings and with one altered threshold or budget; include an interpreter-only diagnostic. Each changed VM configuration needs its own plan and pin. [YJIT production evaluation, MPLR 2023](https://doi.org/10.1145/3617651.3622982) · [Ruby 4 YJIT settings and metrics](https://docs.ruby-lang.org/en/4.0/jit/yjit_md.html)

## What would justify shipping each change?

| Candidate | Primary outcome | Check for displaced cost |
| --- | --- | --- |
| Selective router warmup | First HTTP request in a fresh worker | Master readiness, boot PSS, mounted-route behavior and rollback |
| Remove repeated short-lived allocations | Allocations and natural GC ms per 1,000 warmed requests | Retained bytes after traffic, equivalent output, throughput and p95/p99 |
| Precompiled file cache | Cold deploy boot time and CPU | Cache misses after deploy, disk use, first request and warmed cluster PSS |
| Heap and YJIT settings | Lower cluster PSS at the target throughput | GC work, private dirty memory, boot and warmed tail latency |

Compare each change with the current approved profile at identical settings, then compare the winning combination with ordinary Rails. Set the application's minimum useful improvement and tolerable regressions before running. For this workload, the previous release used 5 MiB as a per-process memory target. Run fresh processes in randomized or counterbalanced pairs, keep cold and warmed phases separate, and add enough requests for stable tail estimates. Report the paired distribution, repeated restart peak, and throughput at the same concurrency. Run request assertions, authenticated flows, jobs, tasks, canary event checks and rollback with instrumentation disabled for the acceptance measurement. The current evidence supports a router-warmup trial; a simultaneous gain in memory, GC, boot and all latency percentiles remains unproven.
