# Real-app benchmark

We exercised a production Rails application in an isolated copy using synthetic data and disabled external networking. The full workload covered requests, an authenticated session, background jobs and tasks. A separate Puma test measured concurrent HTTP traffic. Application-specific routes, data setup and deployment identifiers stay with the application.

## Running a comparable rehearsal

The reference driver expects a Rails app that uses SQLite and a locally installed bundle or deployment image. Keep the following files in a private workload directory.

- `coverage.json` contains the reviewed version 2 manifest with request assertions, canary minimums, rollback and a memory policy.
- `workload.rb seed` prepares synthetic data in the disposable database. On normal invocation, the script exercises the manifest in `PRUNER_WORKLOAD_COVERAGE`, repeating its request list `PRUNER_WORKLOAD_ROUNDS` times (default one). It asserts responses and prints a final JSON line with `eager_load`, `request_count`, `yjit_enabled` and `phases`. The `before_boot` and `after_gc` phases record `rss_kib`, `allocated_objects`, `gc_time_ms` and `collections`. Optional boolean fields ending in `_engine` check framework restoration after rollback.

```sh
script/verify_app_release /path/to/app --workload-dir /path/to/private-workload \
  --runs 5 --request-rounds 10 --output tmp/linux-rehearsal \
  --linux-image "$APP_IMAGE" --gc-growth-factor 1.1 --gc-free-slots-goal-ratio 0.18
```

Set `--extra-requests N` if the script makes additional requests once after its repeated route list. The driver seeds the scratch database, stages the boot hook, exercises shadow and pinned canary modes, measures baseline and candidate, applies the approved rollout patch, and checks restart-based rollback. Treat the output directory as private. It contains a copy of the app, its profile and detailed request logs.

## macOS arm64

On arm64 macOS with Ruby 4.0.10 and Rails 8.1.4.1, runtime evidence kept every Rails framework. Disabling application eager loading and warming the retained Active Record base gave the following medians across five fresh processes per variant. Both baseline and candidate had the gem installed.

| Measure | Baseline | Approved production |
| --- | ---: | ---: |
| Boot time | 946 ms | 657 ms |
| First GET | 0.68 ms | 2.58 ms |
| Warm p95 for eight GETs | 3.29 ms | 1.53 ms |
| RSS after eight GETs × ten rounds | 159.66 MiB | 147.69 MiB |
| RSS after authenticated requests, jobs, tasks and full GC | 160.38 MiB | 155.45 MiB |
| Allocated objects across the full workload | 1,459,460 | 808,789 |
| GC time across the full workload | 133.25 ms | 97.44 ms |
| Collections across the full workload | 18 | 13 |

Savings fell from 25.34 MiB immediately after boot to 10.98 MiB after the request loop in the full workload. Authenticated requests, jobs, tasks and final GC brought the difference to 4.92 MiB, below the 5 MiB target. The request-only measurement saved 11.97 MiB. Individual processes and the two independent measurement suites can differ in heap size.

## Linux arm64

The deployment image used Ruby 4.0.10, Rails 8.1.4.1 and YJIT. Both sides requested the same GC settings. Ruby applied the growth factor of 1.1 and kept its default free-slot goal of 0.40. The approved profile disabled eager loading and warmed Active Record.

| Measure | Baseline | Approved production |
| --- | ---: | ---: |
| Boot | 1,345 ms | 1,064 ms |
| First GET | 1.41 ms | 11.88 ms |
| Warm p95 | 12.59 ms | 12.91 ms |
| Warm p99 | 17.75 ms | 17.61 ms |
| RSS after eight GETs × ten rounds | 152.04 MiB | 142.69 MiB |
| Full workload RSS after GC | 160.09 MiB | 147.57 MiB |
| Objects allocated across full workload | 1,288,463 | 783,326 |
| Live objects after final GC | 369,364 | 329,383 |
| GC time across full workload | 186.06 ms | 132.70 ms |
| GC collections across full workload | 21 | 17 |

The approved profile saved 9.35 MiB (6.15%) in the request benchmark and 12.51 MiB (7.82%) through authenticated requests, local jobs, tasks and final GC. These are medians from five fresh processes per variant. Every measured process reported active YJIT after Rails initialization. Profile verification checked Ruby engine, patchlevel, revision, effective startup YJIT, GC settings, application, and bundle fingerprints. The 83-request canary observed zero unexpected events. Both artifacts in the rollout patch passed `git apply --check` and applied. A production boot with the profile pin served the workload, and rollback restored the app's eager-loading setting.

A separate same-source controlled experiment compared the image defaults with a smaller heap growth factor. Each row represents five fresh processes per variant.

| GC settings | Approved request RSS saved | Full workload RSS saved | Full production GC time | Full production collections |
| --- | ---: | ---: | ---: | ---: |
| Image defaults | 5.34 MiB | 4.50 MiB | 101.36 ms | 11 |
| Growth factor 1.1, effective free-slot goal 0.40 | 9.80 MiB | 12.50 MiB | 123.87 ms | 17 |

Tuning the heap reduced full-workload candidate RSS by 6.51 MiB and cost 22.51 ms of GC time compared with the untuned candidate. The baselines also used their row's settings. The requested goal of 0.18 was below the default minimum of 0.20 and Ruby ignored it. [Target interpreter diagnostics](research/ruby-heap-settings.md)

A separate allocator experiment found that early `GC.compact` could increase memory in this workload. Among seven Linux trials it produced full-workload candidate RSS from about 146 to 168 MiB. Calling `Process.warmup` after initialization also increased memory in the three runs tested. The reference profile uses neither operation. The GC environment values above are explicit benchmark inputs. They affect the balance between memory, collection frequency and CPU time, and should be measured on each application's workload.

## Linux preloaded Puma cluster

The measurements below describe the earlier release rehearsal. The v0.5.0 study also measured each server container's peak through 10,305 requests per boot. [Current cluster results and reproduction commands](research/production-puma-0.5.0.md)

The same approved profile ran under Puma 8.0.5 with a preloaded master, two workers, six threads per worker and eight concurrent HTTP clients. Each variant booted three times. The harness compared responses across eight routes across the reviewed hosts, including redirects and normalized response bodies. All 4,998 requests passed, including 4,608 timed requests. Every worker served traffic. All nine production process summaries recorded zero unexpected events.

| Median across three boots | Baseline | Approved production |
| --- | ---: | ---: |
| Total PSS before first request | 153.14 MiB | 196.30 MiB |
| Total PSS after concurrent traffic | 373.41 MiB | 360.13 MiB |
| Boot | 1,314 ms | 1,008 ms |
| First health request | 4.61 ms | 11.48 ms |
| Warm p95 | 37.71 ms | 32.74 ms |
| Warm p99 | 66.19 ms | 64.41 ms |

PSS divides the cost of shared pages across the processes using them. Summing the master and both workers gives a cluster-wide measure. The profile used 43.16 MiB more at startup and saved 13.29 MiB (3.56%) after traffic. Each paired run saved warmed memory. Allow for the higher startup footprint when replacing workers or running old and new clusters together.

To reproduce, use the tuned rehearsal above with `--output tmp/linux-rehearsal` from the gem checkout. The repository mount makes the rehearsal's frozen gem available at the absolute path in the application's lockfile.

```sh
mkdir -p tmp/puma-evidence
docker run --pull=never --rm --network none --user 0:0 --entrypoint env \
  -v "$PWD:$PWD:ro" -v "$PWD/tmp/linux-rehearsal/application:/prepared:ro" \
  -v "$PWD/tmp/puma-evidence:/evidence:rw" \
  -e RAILS_ENV=production -e RACK_ENV=production -e SECRET_KEY_BASE_DUMMY=1 \
  -e BUNDLE_DEPLOYMENT=0 "$APP_IMAGE" -u DATABASE_URL \
  ruby "$PWD/script/verify_puma_cluster"
```
