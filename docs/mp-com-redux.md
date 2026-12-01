# mp-com-redux production-mode benchmark

The harness runs a committed copy of the application in an isolated directory, installs the working pruner through Bundler, and creates a synthetic article and admin account in fresh SQLite databases. The original checkout stays available throughout the run. The harness requires an existing local app bundle or a local application image with the production bundle, assets tooling and sqlite-vec available. It disables networking.

From the gem checkout, run on the host with the application's Ruby and gemset active.

```sh
script/verify_mp_com_redux ../mp-com-redux --runs 5 --request-rounds 10
```

For a matching local Linux image, use the same workload in Docker.

```sh
script/verify_mp_com_redux ../mp-com-redux \
  --linux-image mp-com-deploy-review:83808be --runs 5 --request-rounds 10
```

The driver prints its output directory. Set `--bundle PATH` to choose another Bundler executable on the host. Use `--no-warm-active-record` to measure the same plan with only eager loading disabled. A run records its gem source SHA-256 and retains a copy under `rails_dependency_pruner/`. Pass that directory to `--gem-source PATH` to compare profiles against identical gem code. Set `--output PATH` to retain the run in a named new directory. Docker runs precompile assets and use the image's production gems, Ruby settings and native libraries. The host runner uses macOS sandbox-exec or Linux unshare. The Docker engine must have access to the gem and output directories.

## What the workload checks

Each round sends eight requests across the public, CMS and private-project hosts. They cover the public home page, health check, static About page, archive, seeded Markdown article, redirect, CMS login form and an unauthorized private page. The workload checks status, expected content and redirect destination. It then signs into the CMS with its CSRF token and cookies and renders the seeded article in the authenticated dashboard.

Two real jobs exercise the empty Cloudflare queue and a missing semantic embedding run. All listed Rake tasks must register. Both Cloudflare invalidation tasks run with the external integration disabled. External delivery, background queue polling, successful private-link consumption and live production traffic require separate coverage.

Runtime evidence drives the plan. The harness stages the generated boot shim, checks ordinary installed boot and shadow behavior, runs the pinned candidate, exercises rollback, and repeats both checks on the final candidate after recording the coverage evidence. The canary sample contains 83 requests at ten rounds. Approval requires the reviewed coverage, app-bound runtime evidence and both environment and request measurements. It stages the approved artifact in the scratch app’s `tmp/`, runs `rollout`, checks and applies the emitted patch with Git, and verifies that the installed profile and manifest match the approved inputs. The harness then repeats the request measurement using that installed production profile.

`application/tmp/approved-requests.json` contains per-process RSS, allocations, collections, GC time and latency for the eight request cases. `modes.json` contains the separate full workload including login, jobs and tasks. `run.json` records median phase values, app revision, environment, approval id and whether the approved request and full workloads reach the 5 MiB target. Full-workload GC counters span application boot through a terminal full collection. Phase RSS snapshots before that final collection reflect the heap state at the time of each observation.

## macOS arm64

On arm64 macOS with Ruby 4.0.10, Rails 8.1.4.1 and mp-com-redux revision `71db384`, runtime evidence kept every Rails framework. Disabling application eager loading and warming the retained Active Record base gave the following medians across five fresh processes per variant. Both baseline and candidate had the gem installed.

| Measure | Baseline | Approved production |
| --- | ---: | ---: |
| Boot time | 946 ms | 657 ms |
| First GET | 0.68 ms | 2.58 ms |
| Warm p95 for eight GETs | 3.29 ms | 1.53 ms |
| RSS after eight GETs × ten rounds | 159.66 MiB | 147.69 MiB |
| RSS after authenticated CMS, jobs, tasks and full GC | 160.38 MiB | 155.45 MiB |
| Allocated objects across the full workload | 1,459,460 | 808,789 |
| GC time across the full workload | 133.25 ms | 97.44 ms |
| Collections across the full workload | 18 | 13 |

Savings fell from 25.34 MiB immediately after boot to 10.98 MiB after the request loop in the full workload. Authenticated CMS, jobs, tasks and final GC brought the difference to 4.92 MiB, below the 5 MiB target. The request-only measurement saved 11.97 MiB. Individual processes and the two independent measurement suites can differ in heap size.

## Linux arm64

The deployment image used Ruby 4.0.10, Rails 8.1.4.1 and YJIT. In the GC tuning experiment, both baseline and candidate used the same two interpreter settings. The approved profile disabled eager loading and warmed Active Record. Reproduce the comparison with the production image.

```sh
script/verify_mp_com_redux ../mp-com-redux \
  --linux-image mp-com-deploy-review:83808be --runs 5 --request-rounds 10 \
  --gc-growth-factor 1.1 --gc-free-slots-goal-ratio 0.18
```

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

The approved profile saved 9.35 MiB (6.15%) in the request benchmark and 12.51 MiB (7.82%) through authenticated CMS, local jobs, tasks and final GC. These are medians from five fresh processes per variant. Every measured process reported active YJIT after Rails initialization. Profile verification checked Ruby engine, patchlevel, revision, effective startup YJIT, GC settings, application, and bundle fingerprints. The 83-request canary observed zero unexpected events. Both artifacts in the rollout patch passed `git apply --check` and applied. A production boot with the profile pin served the workload, and rollback restored the app's eager-loading setting.

A separate same-source controlled experiment compared default Ruby GC settings with the two settings above. Each row represents five fresh processes per variant.

| GC settings | Approved request RSS saved | Full workload RSS saved | Full production GC time | Full production collections |
| --- | ---: | ---: | ---: | ---: |
| Image defaults | 5.34 MiB | 4.50 MiB | 101.36 ms | 11 |
| Growth factor 1.1, free slots goal ratio 0.18 | 9.80 MiB | 12.50 MiB | 123.87 ms | 17 |

Tuning the heap reduced full-workload candidate RSS by 6.51 MiB and cost 22.51 ms of GC time compared with the untuned candidate. The baselines also used their row's settings. The gem leaves both settings under deployment control.

A separate allocator experiment found that early `GC.compact` could increase memory in this workload. Among seven Linux trials it produced full-workload candidate RSS from about 146 to 168 MiB. Calling `Process.warmup` after initialization also increased memory in the three runs tested. The reference profile uses neither operation. The two Ruby GC settings above are explicit benchmark inputs. They affect the balance between memory, collection frequency and CPU time, and should be measured on each application's workload.

## Linux preloaded Puma cluster

The same approved profile ran under Puma 8.0.5 with a preloaded master, two workers, six threads per worker and eight concurrent HTTP clients. Each variant booted three times. The harness compared responses across eight routes on three hosts, including redirects and normalized response bodies. All 4,998 requests passed, including 4,608 timed requests. Every worker served traffic. All nine production process summaries recorded zero unexpected events.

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
  -e BUNDLE_DEPLOYMENT=0 mp-com-deploy-review:83808be -u DATABASE_URL \
  ruby "$PWD/script/verify_puma_cluster"
```
