# How close did Rails get to 100 MB RSS?

**112.96 MiB (118.44 MB) was the lowest verified median after requests, jobs, tasks and a full GC.** We treated 100 MB as 100,000,000 bytes, or 95.37 MiB per process. The gap was **18.44 MB**. Compared with the repeat of the released configuration, the lower-memory profile saved 34.05 MiB against the approved profile and 48.08 MiB against ordinary Rails. All twelve Rails components stayed available. [Original v0.5.0 rehearsal](release-0.5.0.md)

## What saved memory?

Every row used CRuby 4.0.10, Rails 8.1.4.1 and the same locked app on Linux arm64. Each setting had its own approved profile, five fresh ordinary Rails processes and five fresh profiled processes in alternating order. Each process served 83 checked requests, ran two jobs and Rake tasks, then forced a full GC. The ordinary and approved columns in each row share an image and VM settings. GC time covers boot through that final collection.

| Server settings | Ordinary Rails RSS | Approved RSS | Saved by profile | Approved GC time |
| --- | ---: | ---: | ---: | ---: |
| Released settings, YJIT on, glibc | 161.04 MiB | 147.00 MiB | 14.03 MiB | 116.74 ms |
| YJIT on, glibc, valid lower free-slot goal | 155.45 MiB | 140.34 MiB | 15.11 MiB | 150.60 ms |
| YJIT off, glibc, released GC settings | 136.98 MiB | 123.09 MiB | 13.88 MiB | 109.72 ms |
| YJIT off, tuned jemalloc and tighter GC | 125.20 MiB | **112.96 MiB** | 12.25 MiB | 226.50 ms |
| Same settings, without the precompiled bytecode option | 125.16 MiB | 113.30 MiB | 11.86 MiB | 211.51 ms |

The released configuration used a heap growth factor of 1.1. CRuby ignored its requested free-slot goal of 0.18 because the default minimum was 0.20. With YJIT still on, setting the minimum to 0.10 allowed Ruby to apply the 0.18 goal and saved another 6.67 MiB on the approved profile. Turning off YJIT alone saved 23.91 MiB with the released GC settings. The last two rows combined an allocator change with tighter GC, so the 112.96 MiB result measures their combined effect. [Ruby startup diagnostics](ruby-heap-settings.md) · [YJIT memory usage](https://docs.ruby-lang.org/en/4.0/jit/yjit_md.html)

For the lowest row with bytecode enabled, the five approved RSS samples were **113.09, 112.98, 112.96, 112.54 and 112.77 MiB**. Median RSS just after boot was 99.45 MiB. A separate request-only test ended at 106.72 MiB. Including jobs and tasks raised the result to 112.96 MiB. Each rehearsal checked its production pin, exercised shadow and canary modes, applied the rollout patch and verified a disable-and-restart rollback. The verifier's memory gate checks savings against ordinary Rails. The 100 MB absolute budget is a separate measurement. [Release verification procedure](../real-app-benchmark.md)

## What did it cost under HTTP traffic?

Four alternating pairs compared the released and lower-memory approved profiles in preloaded Puma 8.0.5. Each server had two workers with six threads each. Eight clients used the same Ruby image for both server configurations. Each boot served 10,305 checked HTTP requests, including 10,240 in the timed window. Across **82,440 requests**, the reviewed response checks matched and every master and worker reported the expected profile with zero unexpected events. Each timed window lasted about 9 to 11 seconds.

| Median across four boots per setting | Released, YJIT on | Lower memory, YJIT off |
| --- | ---: | ---: |
| Peak memory charged to the entire server cgroup | 370.44 MiB | **200.03 MiB** |
| Largest individual server process RSS after traffic | 187.12 MiB | **122.40 MiB** |
| Warm throughput | **1,082.54 requests/s** | 964.73 requests/s |
| Warm p99 latency | **31.05 ms** | 32.58 ms |

Throughput fell **10.9%** and warm p99 rose **1.53 ms** on this host. The server cgroup combines the master, both workers and memory Linux charges to their cgroup. Per-process RSS includes shared pages in each process that maps them. The 170.41 MiB reduction in cluster peak and the 34.05 MiB reduction in single-process post-GC RSS answer different capacity questions. These short synthetic runs support a limited live canary with the target app's traffic, worker turnover and latency budget. [Linux cgroup memory accounting](https://docs.kernel.org/admin-guide/cgroup-v2.html#memory-interface-files) · [Production rollout checks](../production-readiness.md)

## When do workers cross 100 MB?

**Start the next investigation at the first HTTP requests in a fresh Puma worker.** All eight workers in the short test started below the 95.37 MiB budget with the approved lower-memory profile. All eight were above budget after the cluster had served 129 requests. Each worker gained 18.28–20.18 MiB of RSS. The same image with ordinary Rails also grew during this window, starting from a higher baseline.

| Server and requests per cluster | Worker RSS at readiness | Worker RSS after traffic | Paired RSS growth | Paired private dirty growth |
| --- | ---: | ---: | ---: | ---: |
| Ordinary Rails, 129 | 109.89 MiB | 125.41 MiB | +15.48 MiB | +31.54 MiB |
| Approved profile, 129 | 93.80 MiB | 112.66 MiB | **+19.00 MiB** | +36.81 MiB |
| Approved profile, 10,305 | 93.69 MiB | 122.19 MiB | **+28.44 MiB** | +45.73 MiB |

Each row covers four fresh two-worker boots and reports medians across the eight workers. Growth pairs the same worker's PID at readiness and after traffic within each boot. The two request counts used separate boots with the same lower-memory server image, eight reviewed request types, eight clients and observer image. The response checks matched across both lengths, and all profiled processes reported the expected pin with zero unexpected events. The short run reproduced about two thirds of the longer run's median RSS growth. A shared page becoming private can raise private dirty memory without adding a resident page to that worker. [Process memory sampling](../../script/puma_workload.rb) · [Linux page accounting](https://docs.kernel.org/filesystems/proc.html)

**Next experiment.** Take snapshots at readiness, after each worker's first response, after one rotation through the reviewed requests, and after repeated traffic. Group newly loaded files by gem. Alongside RSS and private dirty pages, record Ruby heap occupancy per size pool and jemalloc's allocated, active and resident bytes. In a separate diagnostic replay, trace allocations across the interval and follow objects that survive a full GC back to their owner. The combined evidence can distinguish a dependency or cache that stays resident from temporary request work or pages that workers stop sharing. [Ruby heap counters](https://docs.ruby-lang.org/en/4.0/GC.html#method-c-stat_heap) · [jemalloc statistics](https://jemalloc.net/jemalloc.3.html#stats.allocated)

Test one change against the largest persistent owner, such as deferring a whole dependency to the workload that uses it or bounding a cache. Repeat the uninstrumented full workload and compare per-process RSS, cluster peak, throughput and warm p99. A Spinel follow-up makes sense if the native representation can displace a measured Ruby structure large enough to matter. [Previous native candidate](spinel-template-path.md#which-code-is-large-enough-to-matter)

For throughput, the next comparison is YJIT off versus on with the same jemalloc and GC settings. The previous 10.9% difference covered changes to all three. Holding two fixed will show how many requests per second YJIT recovers and what they cost in MiB. [YJIT memory experiments](ruby-performance.md#5-account-for-jit-memory-on-sustained-traffic)

To reproduce the short comparison, use the lower-memory rehearsal built below. The longer comparison uses `--rounds 160`.

```sh
script/verify_puma_peak tmp/memory-rehearsal --observer-image ruby:4.0.10-slim \
  --runs 4 --rounds 1 --output tmp/puma-first-requests
```

## What else did we try?

- **A native Rails method.** Spinel compiled a frequently called Action View helper. Against a Ruby control with the same loader, native RSS increased in all 12 matched groups. [Source, parity checks and native RSS](spinel-template-path.md)
- **Allocator settings with YJIT on.** In a separate four-group diagnostic on the approved profile, glibc measured 149.89 MiB, tuned glibc 149.66 MiB, default jemalloc 148.08 MiB and tuned jemalloc 144.68 MiB. The cross-allocator diagnostic used a different harness from the release table. [jemalloc arenas and decay](https://jemalloc.net/jemalloc.3.html)
- **Compaction and allocator caches.** In four lower-memory diagnostic groups, automatic Ruby compaction moved median RSS from 113.03 to 112.60 MiB and GC time from 230 to 408 ms. Disabling jemalloc's thread cache and retention together moved RSS to 112.90 MiB. Enabling both experiments reached 112.48 MiB with 379 ms of GC. Those configurations have diagnostic measurements only. [Ruby GC compaction](https://docs.ruby-lang.org/en/4.0/GC.html#method-c-auto_compact) · [jemalloc options](https://jemalloc.net/jemalloc.3.html)

## Repeat on your release

First rehearse the released settings against your own workloads. For the interpreter-only variant, set `config.yjit = false` in the disposable app's production configuration and `RUBY_YJIT_ENABLE=0` in its release image. The verifier archives the app's committed revision. It records the startup and workload YJIT state. Keep the same app, dependency versions and synthetic inputs across configurations. [Baseline rehearsal command](release-0.5.0.md#repeat-with-your-app)

For the lowest verified configuration we used Debian's arm64 `libjemalloc2` 5.3.0-3. Install a matching library in the candidate image and set `LD_PRELOAD` to its path. We used one allocator arena and zero decay delay for unused pages. For example, an arm64 Debian image with the packaged library can use these Dockerfile settings. [jemalloc runtime configuration](https://jemalloc.net/jemalloc.3.html)

```dockerfile
ENV RUBY_YJIT_ENABLE=0 \
    LD_PRELOAD=/usr/lib/aarch64-linux-gnu/libjemalloc.so.2 \
    MALLOC_CONF=narenas:1,dirty_decay_ms:0,muzzy_decay_ms:0
```

The release command below uses the example workload's three extra requests and ten rotations. Set those counts for your workload. For the YJIT-on GC-only comparison, use the original app and image with growth factor `1.1`, minimum `0.10` and goal `0.18`.

```sh
script/verify_app_release /path/to/candidate-app --linux-image app-memory:local \
  --workload-dir /path/to/private-workload --extra-requests 3 \
  --runs 5 --request-rounds 10 --gc-growth-factor 1.03 \
  --gc-free-slots-min-ratio 0.03 --gc-free-slots-goal-ratio 0.08 \
  --warm-router --cache-static-paths --precompiled-iseq --noop-railties \
  --output tmp/memory-rehearsal

script/verify_puma_peak tmp/linux-rehearsal \
  --compare-rehearsal tmp/memory-rehearsal --observer-image ruby:4.0.10-slim \
  --runs 4 --rounds 160 --output tmp/memory-clusters
```

The cluster command expects both rehearsal directories and the observer image to exist locally. It uses each rehearsal's approved pin and server image, holds the client image constant, and alternates the order of the two server configurations. Its report includes per-process RSS, server cgroup peak, latency and request counts. [Cluster verifier](../../script/verify_puma_peak)
