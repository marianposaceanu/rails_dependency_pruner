# Peak Puma memory with v0.5.0

**The approved profile saved 28.74 MiB of peak server memory (7.10%) on the longer workload.** Warm p99 latency increased from 28.37 to 30.19 ms. The profile served 35,913 synthetic requests across nine fresh clusters with zero unexpected events. This supports an app-specific live canary with a latency budget and a rehearsed rollback. [How the profile was approved](release-0.5.0.md#what-the-canary-approval-covers) · [Rollout procedure](../rollout.md)

## What ran

```text
Preparation container        Server container             Client container
copy app and build cache --> Puma master                  8 HTTP clients
                              +-- worker (6 threads) <---- loopback GETs
                              +-- worker (6 threads) <---- response checks
                              |
                              +-- Linux records peak memory for this cgroup
```

All configurations used the same locked Rails 8.1.4.1 release, synthetic data, Puma 8.0.5, CRuby 4.0.10 with YJIT, and Linux arm64. The server used the release profile's GC settings. Ordinary Rails ran with the pruner disabled. Production ran the approved v0.5.0 profile by ID. The third configuration added one experimental operation in the preloaded master immediately before fork. Every boot got a fresh server cgroup and release copy, including bytecode precompiled at the path Puma would use. [Release settings](release-0.5.0.md#workload-and-controls) · [Puma preloading](https://puma.io/puma/)

Each cluster served one first request and 64 warmup requests. Eight clients then rotated through eight reviewed GETs for 12 or 160 rounds. The run order rotated within groups of three configurations. The verifier compared status, redirect, content type and normalized visible content, checked the expected body text, and confirmed that both workers served traffic. All **107,739** requests passed across the 27 boots. All 54 master and worker summaries from the two profile configurations reported zero unexpected events.

## Peak memory and latency

Figures are medians across fresh boots. Warm percentiles and throughput use each boot's timed requests. Readiness runs from launching Puma until the control socket reports both workers ready, polled every 100 ms.

| 10,305 requests per cluster, three boots each | Ordinary Rails | Approved v0.5.0 | Approved + pre-fork warmup |
| --- | ---: | ---: | ---: |
| Peak server cgroup memory | 404.88 MiB | 376.14 MiB | 362.47 MiB |
| Combined PSS before first request | 154.21 MiB | 174.42 MiB | 126.22 MiB |
| Combined PSS after traffic | 405.12 MiB | 378.86 MiB | 364.37 MiB |
| Combined private dirty memory after traffic | 333.32 MiB | 318.96 MiB | 296.87 MiB |
| Both workers ready | 1,304 ms | 900 ms | 902 ms |
| First HTTP request | 3.73 ms | 3.36 ms | 4.60 ms |
| Warm p95 / p99 | 16.50 / 28.37 ms | 17.21 / 30.19 ms | 17.66 / 31.33 ms |
| Timed requests per second | 1,165 | 1,131 | 1,128 |

| 833 requests per cluster, six boots each | Ordinary Rails | Approved v0.5.0 | Approved + pre-fork warmup |
| --- | ---: | ---: | ---: |
| Peak server cgroup memory | 381.88 MiB | 350.88 MiB | 332.43 MiB |
| Combined PSS after traffic | 386.93 MiB | 356.57 MiB | 338.04 MiB |
| Both workers ready | 1,305 ms | 906 ms | 906 ms |
| First HTTP request | 4.25 ms | 5.77 ms | 4.72 ms |
| Warm p95 / p99 | 34.06 / 64.26 ms | 31.98 / 60.79 ms | 33.32 / 58.88 ms |
| Timed requests per second | 715 | 717 | 702 |

The approved profile reduced peak memory in all nine matched groups. Startup memory and first-request latency varied. In two of the six shorter profile runs the first request took over 20 ms, reaching **23.69 ms**. The slowest ordinary first request was **5.44 ms**. In the longer runs the profile used about 20 MiB more proportional memory at readiness, then used less after traffic. Both startup and traffic matter when choosing headroom.

Linux `memory.peak` recorded the high-water mark charged to the fresh server cgroup from launch through the final request check. The preparer and HTTP clients ran in separate cgroups. PSS divides shared pages proportionally among processes, so the sum of the master and both workers' PSS can differ from cgroup accounting. Private dirty memory counts modified pages private to each process. The test used the container runtime's unrestricted `memory.max` and recorded zero OOM events. [Kernel cgroup memory accounting](https://docs.kernel.org/admin-guide/cgroup-v2.html#memory-interface-files) · [Kernel process memory accounting](https://docs.kernel.org/filesystems/proc.html)

## Preparing the master before fork

```text
Preload Rails --> Process.warmup --> fork workers --> serve traffic
                       |                  |
                 Ruby prepares       workers inherit
                 the master heap     the master's pages
```

Ruby 4's `Process.warmup` asks the VM to prepare its heap after boot. Puma can run it once before forking workers, which initially share the master's memory pages. In this experiment the hook saved another **13.67 MiB** of median peak memory on the longer workload. Warm p99 also rose from **30.19 to 31.33 ms**. The released profile uses the app's existing Puma configuration. The verifier offers the hook as an experiment for apps with preloaded workers. [Ruby's implementation](https://docs.ruby-lang.org/en/4.0/Process.html#method-c-warmup) · [Earlier single-process warmup results](../real-app-benchmark.md#linux-arm64)

## Peak samples

Each row is one matched group. Values are server cgroup peaks in MiB.

| Requests per boot | Group | Ordinary Rails | Approved v0.5.0 | Approved + pre-fork warmup |
| ---: | ---: | ---: | ---: | ---: |
| 833 | 1 | 383.11 | 353.86 | 332.02 |
| 833 | 2 | 382.15 | 347.01 | 320.61 |
| 833 | 3 | 381.35 | 345.14 | 334.15 |
| 833 | 4 | 381.32 | 347.90 | 330.68 |
| 833 | 5 | 381.61 | 356.34 | 332.84 |
| 833 | 6 | 382.65 | 355.24 | 339.50 |
| 10,305 | 1 | 400.80 | 376.14 | 362.47 |
| 10,305 | 2 | 404.88 | 376.13 | 361.01 |
| 10,305 | 3 | 408.39 | 377.06 | 364.97 |

## Repeat on your release

From the repository checkout, run the Linux release rehearsal with `--output tmp/linux-rehearsal`, or substitute the original path to a completed rehearsal below. Use the same local Docker image and a host that exposes cgroup v2 `memory.peak`. The verifier reads the app's reviewed GET requests and pinned profile, then writes private per-boot metrics and logs to the output directory. Its observer shares the server's PID and loopback network namespaces and uses `SYS_PTRACE` to read Linux process metrics across containers. [Release rehearsal command](release-0.5.0.md#repeat-with-your-app) · [Cluster verifier](../../script/verify_puma_peak)

```sh
script/verify_puma_peak tmp/linux-rehearsal --runs 6 --rounds 12 \
  --prefork-warmup --output tmp/puma-short

script/verify_puma_peak tmp/linux-rehearsal --runs 3 --rounds 160 \
  --prefork-warmup --output tmp/puma-long
```

The two-configuration comparison is the default. Add `--prefork-warmup` for the third column above. If you adopt a hook in the app's Puma configuration, regenerate the profile against that source and rehearse it before deployment.

## What remains for a wider rollout

The longer timed window lasted about nine seconds per cluster. The original approval used an 83-request synthetic canary. For a wider rollout, observe the target release under its real route mix and container limit, including worker replacement while old and new processes overlap. Exercise queue polling, retries and external deliveries, compare first-request and p95/p99 latency with the app's limits, and demonstrate disable-and-restart rollback for web and background workers. [Production checklist](../production-readiness.md) · [Canary and rollback](../rollout.md)
