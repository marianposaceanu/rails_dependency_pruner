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

The driver prints its output directory. Set `--bundle PATH` to choose another Bundler executable on the host. Set `--output PATH` to retain the run in a named new directory. Docker runs precompile assets and use the image's production gems, Ruby settings and native libraries. The host runner uses macOS sandbox-exec or Linux unshare. The Docker engine must have access to the gem and output directories.

## What the workload checks

Each round sends eight requests across the public, CMS and private-project hosts. They cover the public home page, health check, static About page, archive, seeded Markdown article, redirect, CMS login form and an unauthorized private page. The workload checks status, expected content and redirect destination. It then signs into the CMS with its CSRF token and cookies and renders the seeded article in the authenticated dashboard.

Two real jobs exercise the empty Cloudflare queue and a missing semantic embedding run. All listed Rake tasks must register. Both Cloudflare invalidation tasks run with the external integration disabled. External delivery, background queue polling, successful private-link consumption and live production traffic require separate coverage.

Runtime evidence drives the plan. The harness stages the generated boot shim, checks ordinary installed boot and shadow behavior, runs the pinned candidate, exercises rollback, and repeats both checks on the final candidate after recording the coverage evidence. The canary sample contains 83 requests at ten rounds. Approval requires the reviewed coverage, app-bound runtime evidence and both environment and request measurements. The harness then repeats the request measurement against the approved production profile.

`application/tmp/approved-requests.json` contains per-process RSS, allocations, collections, GC time and latency for the eight request cases. `modes.json` contains the separate full workload including login, jobs and tasks. `run.json` records median phase values, app revision, environment, approval id and whether the approved request and full workloads reach the 5 MiB target. Full-workload GC counters span application boot through a terminal full collection. Phase RSS snapshots before that final collection reflect the heap state at the time of each observation.

## Measurements

On arm64 macOS with Ruby 4.0.10, Rails 8.1.4.1 and mp-com-redux revision `71db384`, runtime evidence kept every Rails framework. Disabling application eager loading and warming the retained Active Record base gave the following medians across five fresh processes per variant. Both baseline and candidate had the gem installed.

| Measure | Baseline | Approved production |
| --- | ---: | ---: |
| Boot time | 959 ms | 670 ms |
| First GET | 0.71 ms | 3.17 ms |
| Warm p95 for eight GETs | 3.10 ms | 1.59 ms |
| RSS after eight GETs × ten rounds | 160.70 MiB | 153.50 MiB |
| RSS after authenticated CMS, jobs, tasks and full GC | 160.98 MiB | 156.28 MiB |
| Allocated objects across the full workload | 1,459,457 | 808,658 |
| GC time across the full workload | 124.25 ms | 84.35 ms |
| Collections across the full workload | 18 | 12 |

Savings fell from 23.72 MiB immediately after boot to 6.17 MiB after the request loop in the full workload. Authenticated CMS, jobs, tasks and final GC brought the difference to 4.70 MiB, below the 5 MiB target. The request-only measurement saved 7.20 MiB. Individual processes and the two independent measurement suites can differ in heap size.
