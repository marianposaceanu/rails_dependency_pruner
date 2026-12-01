# Fewer allocations on repeated Rails requests

**v0.3.0 reduced warmed allocations by 20 objects per request and cut median first-request latency from 11.49 to 3.63 ms** compared with the approved v0.2.1 profile on this workload. Whole-process RSS after 320 requests was 0.23 MiB higher. The previous profile remains the reference for judging the cost of these two options together.

## What changed

One warmed pass over eight reviewed requests, with allocation-source tracing active and GC paused, produced 216 objects attributed to the stock Rails static-file readability check. Rails constructs absolute filenames while looking for ordinary, HTML, gzip and Brotli files. The released option precomputes the names for up to 128 reviewed literal GET or HEAD paths. Rails still checks the filesystem on each request. Files that appear after boot go through Rails' normal readability, negotiation and serving logic. The test suite also exercises deletion, HEAD, compressed assets and independent public roots. [Rails static middleware](https://raw.githubusercontent.com/rails/rails/v8.1.4.1/actionpack/lib/action_dispatch/middleware/static.rb)

Router warmup belongs **after Rails draws the routes**. An early prototype ran in `after_initialize` and warmed a matcher that Rails subsequently replaced. Median first-request time stayed at 10.63 ms, compared with 10.45 ms in its control. A late initializer ordered against Rails' finisher also disturbed framework initialization in shadow. The release subscribes to `after_routes_loaded` only when the option is active. The regression test inspects the final matcher before serving a request. [Rails finisher](https://raw.githubusercontent.com/rails/rails/v8.1.4.1/railties/lib/rails/application/finisher.rb) · [Earlier isolated warmup experiment](ruby-performance.md#1-find-the-cold-work-then-decide-when-to-do-it)

## Side by side with the previous release

Six fresh Linux arm64 processes per version, arranged in alternating pairs, used CRuby 4.0.10, Rails 8.1.4.1, YJIT and the same GC settings. Each process replayed eight reviewed requests 40 times with status, body and redirect checks. The first round was excluded from warmed statistics. Live slots and Linux memory counters were sampled after a final full GC. Natural GC time excludes that forced collection.

| Median per process | Approved v0.2.1 | Approved v0.3.0 |
| --- | ---: | ---: |
| Rails initialization | 851.27 ms | 844.86 ms |
| First request | 11.49 ms | 3.63 ms |
| Objects per warmed request | 1,822.80 | 1,802.51 |
| Allocations through initialization and 320 requests | 1,166,497 | 1,160,622 |
| Natural GC time | 134.73 ms | 133.23 ms |
| Live slots after full GC | 308,087 | 308,310 |
| RSS / private dirty after full GC | 149.90 / 132.78 MiB | 150.13 / 133.00 MiB |
| Warm p95 / p99 | 7.16 / 18.15 ms | 7.56 / 17.00 ms |
| Sequential warmed requests/s | 499 | 489 |

The first request improved in every pair. The static path table trades a small number of retained strings for fewer temporary strings. These samples support lower warmed allocations. Warm throughput and p95 moved in the opposite direction. Timing and memory varied across processes. [Per-process samples](request-path-samples.md)

A separate release rehearsal compared the entire v0.3.0 profile with ordinary Rails. Five fresh runs per side exercised 83 requests, two jobs and tasks. The profile saved **11.78 MiB** after full GC, 506,177 allocations and 54.70 ms of GC time. Approval, production-mode replay and disable-and-restart rollback passed. The two comparisons answer different questions. [Rehearsal method](../real-app-benchmark.md)
