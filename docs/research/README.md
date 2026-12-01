# Research notes

Each experiment names its control, Ruby and Rails versions, workload and sample size. The published results contain aggregate measurements. Repeating a test on your own release is the way to find out which tradeoffs carry over.

| Question | Where to start |
| --- | --- |
| Why does a warm Rails worker grow while serving the same requests? | [Memory at 32, 512 and 2,048 responses, surviving records and template data](warm-worker-retention.md) |
| Can smaller Action View buffers reduce memory during rendering? | [Temporary allocation sizes, rendering behavior and busy worker RSS](action-view-render-buffers.md) |
| How much does a Rails-only change save during worker replacement? | [Active Record SQLite helpers, matched RSS and 82,440 HTTP requests](rails-worker-replacement.md) · [Adapter behavior and delegation memory](active-record-ddl-loading.md) |
| Should Puma's master load models or generate their attribute methods? | [Three configurations, 343 methods and 92,745 checked HTTP requests](rails-worker-replacement.md#does-generating-model-methods-before-fork-help) |
| Are Action View's date selector and the route inspector worth deferring? | [Forty fresh processes, Ruby object storage and RSS](view-and-inspector-loading.md) |
| Does deferred Action Mailbox work when Rails loads before Mail? | [The v0.5.1 boot-order, address equality and concurrency fix](action-mailbox-first-use.md) |
| Is v0.5.0 ready for a production canary? | [Peak server memory, latency and outstanding live checks](production-puma-0.5.0.md) |
| Can this Rails process fit in 100 MB? | [The 98.03 MB custom image and worker replacement](rails-worker-replacement.md) · [Cold-feature costs](on-demand-lexers-and-parsers.md) · [Five configurations using stock dependencies](100mb-rss.md) |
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

## Run the research tools

All five tools below run from a repository checkout with Ruby 4.x. The Linux rehearsals also use Docker and a local image containing your application's bundle. Keep raw heap dumps and workload inputs private.

| To answer this question | Run this tool |
| --- | --- |
| Does my profile pass the workload and roll back cleanly? | [verify_app_release](../../script/verify_app_release) prepares the app and records the approved release. |
| What does that release cost under concurrent requests or worker replacement? | [verify_puma_peak](../../script/verify_puma_peak) takes the rehearsal directory and measures fresh Puma clusters. |
| Which large objects survived, and what refers to them? | [summarize_worker_heap](../../script/summarize_worker_heap) reads a CRuby JSONL heap dump and follows the largest traced objects. |
| How much data is reachable only through records, templates or buffers? | [summarize_warm_worker_heap](../../script/summarize_warm_worker_heap) follows the reference graph from the recorded roots. |
| How much generated code came from Active Support delegation? | [delegation_heap.rb](../../script/rails_feature_loading/delegation_heap.rb) counts instruction sequences and their declaration frameworks for the pinned Rails 8.1.4.1 experiment. |
