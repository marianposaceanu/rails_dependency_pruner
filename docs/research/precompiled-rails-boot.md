# Precompiled Ruby instructions in a real Rails boot

**A read-only Bootsnap cache cut median Rails initialization from 826 to 657 ms, with 2.64 MiB more RSS after traffic.** The comparison held the app, bundle, Ruby settings, router warmup and static path optimization constant. This is a startup option for releases that can afford the measured memory and image costs.

## Reproduce the deployment setup

For an app that does not configure Bootsnap, add `gem "bootsnap", require: false` to the production bundle and commit the resolved lockfile. In the release image, after installing the bundle and copying the application to its final path, build the cache.

```sh
bundle exec bootsnap --cache-dir vendor/pruner-cache precompile \
  -j 0 --no-yaml --gemfile app lib config
```

Include the cache in the trusted, read-only release alongside its source. Use the same CRuby build, architecture, bundle, compiler settings, paths and source timestamps in the serving image. Cached instructions are executable code. Add `--precompiled-iseq` to `plan`, measure the new profile, and rehearse rollback. The option enables only read-only instruction caching. Rails apps that already use `bootsnap/setup` can precompile their existing cache using the same Bootsnap CLI and evaluate that deployment separately. [Bootsnap precompilation and cache keys](https://github.com/rails/bootsnap/blob/v1.26.2/README.md#compilation-caching)

```text
Release build                     Serving process
Ruby source and locked gems       require a Ruby file
           |                              |
       precompile                    Bootsnap lookup
           |                          /          \
   read-only image cache          valid entry    missing or stale
                                      |                 |
                                 load bytecode     compile source
```

## The isolated comparison

Six adjacent on/off pairs alternated order on Linux arm64 with CRuby 4.0.10, Rails 8.1.4.1 and Bootsnap 1.26.2. Both arms used freshly started processes, the same source paths on the container filesystem, a pinned canary profile, YJIT and identical GC settings. Each ran eight checked requests 40 times. The control differed by one profile setting. The filesystem could remain warm between processes.

| Median per process | Cache off | Cache on |
| --- | ---: | ---: |
| Rails initialization | 826.13 ms | 656.59 ms |
| First request | 3.35 ms | 3.10 ms |
| Objects allocated through boot and 320 requests | 1,160,709 | 1,138,590 |
| Objects per warmed request | 1,802.48 | 1,802.42 |
| Natural collections / GC time | 20 / 129.08 ms | 20 / 130.89 ms |
| Live slots after full GC | 308,447 | 310,392 |
| Post-GC RSS / private dirty | 149.62 / 132.17 MiB | 152.26 / 134.62 MiB |
| Warm p95 / p99 | 7.38 / 18.20 ms | 9.08 / 17.99 ms |
| Sequential warmed requests/s | 499 | 468 |

Initialization improved in all six pairs by 145–196 ms. The cache added 38.13 MiB of file contents (4,898 files, including one diagnostic file) and took 1.84 s to prepare on this machine. Fewer allocations during initialization did not translate into lower retained memory or faster steady traffic in this run.

A separate instrumented Rails boot recorded 1,781 hits and 13 misses. Changing a precompiled fixture and adding a new source file produced one stale entry and one miss. Both returned the updated source values. File lists and SHA-256 contents of the prebuilt cache matched before and after the runs. Instrumentation was off for the timing comparison. [Bootsnap instrumentation](https://github.com/rails/bootsnap/blob/v1.26.2/README.md#instrumentation)

A separate v0.4.0 approval rehearsal compared the entire optimized profile with ordinary Rails in the same deployment bundle. Across five processes per arm the full workload saved 14.13 MiB after full GC, 532,066 allocations and 46.49 ms of GC time. All reviewed requests, jobs, tasks, rollout and restart rollback passed. [Release rehearsal method](../real-app-benchmark.md)

## Per-process samples

| Run | Cache | Init ms | Total allocations | Post-GC RSS KiB | First ms | Warm p95 ms |
| ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 1 | off | 819.92 | 1160738 | 153272 | 3.35 | 7.04 |
| 2 | on | 623.86 | 1138590 | 155720 | 3.13 | 9.15 |
| 3 | on | 642.56 | 1138619 | 155832 | 3.09 | 9.20 |
| 4 | off | 825.02 | 1160702 | 153124 | 3.36 | 7.40 |
| 5 | off | 842.72 | 1160726 | 153140 | 3.39 | 7.41 |
| 6 | on | 670.61 | 1138638 | 155992 | 2.96 | 10.14 |
| 7 | on | 627.29 | 1138558 | 155808 | 3.16 | 7.80 |
| 8 | off | 813.98 | 1160697 | 153496 | 3.19 | 7.53 |
| 9 | off | 827.24 | 1160692 | 153380 | 3.34 | 7.36 |
| 10 | on | 682.60 | 1138590 | 156036 | 3.08 | 7.58 |
| 11 | on | 682.05 | 1138581 | 156000 | 3.11 | 9.01 |
| 12 | off | 853.45 | 1160715 | 153152 | 3.68 | 7.13 |
