# Research notes

Each experiment names its control, Ruby and Rails versions, workload and sample size. The published results contain aggregate measurements. Repeating a test on your own release is the way to find out which tradeoffs carry over.

| Question | Where to start |
| --- | --- |
| Is v0.5.0 ready for a production canary? | [Peak server memory, latency and outstanding live checks](production-puma-0.5.0.md) |
| Can this Rails process fit in 100 MB? | [The 98.72 MB custom image, busy workers and cold-feature costs](on-demand-lexers-and-parsers.md) · [Five configurations using stock dependencies](100mb-rss.md) |
| What stays in memory during the first HTTP requests? | [Six worker traces, the VM table and Rouge's interned strings](worker-memory-ownership.md) · [Worker growth after 129 and 10,305 requests](100mb-rss.md#when-do-workers-cross-100-mb) |
| How much throughput does YJIT buy with the allocator and GC fixed? | [Four paired Puma comparisons and the cost per process](worker-memory-ownership.md#how-much-speed-does-yjit-buy-on-the-same-small-heap) |
| Does compiling an isolated Rails method with Spinel save memory? | [Rails behavior checks, native calls and 12 paired RSS measurements](spinel-template-path.md) |
| Can preparing the Ruby heap before Puma forks save more memory? | [Pre-fork warmup, private dirty pages and p99](production-puma-0.5.0.md#preparing-the-master-before-fork) |
| Did Ruby apply the requested GC settings? | [Validated ratio bounds and how to see startup diagnostics](ruby-heap-settings.md) |
| Can unused Rails engines be omitted safely? | [Six public boot configurations, generated railties and a route-loss counterexample](optional-railties.md) |
| Does precompiled Ruby bytecode help a real Rails boot? | [Cache build, 12 process samples and the RSS cost](precompiled-rails-boot.md) |
| What improved when the release warmed routes and reused static filenames? | [v0.3.0 versus v0.2.1](reviewed-request-paths.md) · [All 12 process samples](request-path-samples.md) |
| Which Ruby objects should I remove to reduce process memory? | [Object lifetime, GC and resident pages](object-lifetime-and-rss.md) |
| What caused the first request to slow down after deferring eager loading? | [Tracing Rails route construction](ruby-performance.md#1-find-the-cold-work-then-decide-when-to-do-it) |
| Does preloading the route matcher help a two-worker Puma cluster? | [First request, startup and shared memory](ruby-performance.md#what-changes-in-a-real-puma-cluster) · [Cluster samples](route-warmup-clusters.md) |
| What did the other Ruby experiments show? | [Compiled code, heap pools and YJIT](ruby-performance.md#2-separate-code-that-was-parsed-loaded-and-executed) · [Single-process samples](route-warmup-processes.md) |
| What does the complete release save compared with ordinary Rails? | [v0.5.0 results, samples and reproduction](release-0.5.0.md) · [Earlier release benchmarks](../real-app-benchmark.md) |
