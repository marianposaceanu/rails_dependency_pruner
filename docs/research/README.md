# Research notes

Each experiment names its control, Ruby and Rails versions, workload and sample size. The published results contain aggregate measurements. Repeating a test on your own release is the way to find out which tradeoffs carry over.

| Question | Where to start |
| --- | --- |
| Does precompiled Ruby bytecode help a real Rails boot? | [Cache build, 12 process samples and the RSS cost](precompiled-rails-boot.md) |
| What improved when the release warmed routes and reused static filenames? | [v0.3.0 versus v0.2.1](reviewed-request-paths.md) · [All 12 process samples](request-path-samples.md) |
| Which Ruby objects should I remove to reduce process memory? | [Object lifetime, GC and resident pages](object-lifetime-and-rss.md) |
| What caused the first request to slow down after deferring eager loading? | [Tracing Rails route construction](ruby-performance.md#1-find-the-cold-work-then-decide-when-to-do-it) |
| Does preloading the route matcher help a two-worker Puma cluster? | [First request, startup and shared memory](ruby-performance.md#what-changes-in-a-real-puma-cluster) · [Cluster samples](route-warmup-clusters.md) |
| What did the other Ruby experiments show? | [Compiled code, heap pools and YJIT](ruby-performance.md#2-separate-code-that-was-parsed-loaded-and-executed) · [Single-process samples](route-warmup-processes.md) |
| How does the full deployment rehearsal compare with ordinary Rails? | [Release benchmark, production gates and rollback](../real-app-benchmark.md) |
