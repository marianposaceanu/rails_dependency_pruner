# v0.5.0 production rehearsal

**The full workload saved 14.24 MiB of post-GC RSS per process (8.85%).** The approved profile kept all twelve indexed Rails components. It disabled eager loading, warmed Active Record and the drawn route matcher, reused reviewed static filenames, and read precompiled Ruby instructions from the deployment image. The reviewed optional engine list was empty.

## Workload and controls

The rehearsal used an isolated release copy, CRuby 4.0.10, Rails 8.1.4.1, Linux arm64, Bootsnap 1.26.2 and synthetic data. Both sides used the same locked bundle with Bootsnap available, YJIT, `RUBY_GC_HEAP_GROWTH_FACTOR=1.1` and `RUBY_GC_HEAP_FREE_SLOTS_GOAL_RATIO=0.18`. Ruby accepted the growth factor of 1.1 and ignored the requested free-slot goal of 0.18. Its default minimum was 0.20. Ordinary Rails booted with the pruner disabled. Every measured production process used the approved profile ID. These measurements cover an isolated app and the workload described here. [Target interpreter diagnostics](ruby-heap-settings.md)

Five fresh processes per side ran in alternating order. Each served eight reviewed requests ten times, completed three authenticated requests, then ran two jobs and Rake tasks. The request-only latency comparison used a separate five processes per side. The two sides shared each comparison's instrumentation and assertions.

| Full workload metric | Ordinary Rails | Approved profile | Difference |
| --- | ---: | ---: | ---: |
| RSS after final full GC | 160.97 MiB | 146.73 MiB | −14.24 MiB |
| Objects allocated during boot and workload | 1,290,906 | 758,582 | −532,324 |
| Live Ruby heap slots after GC | 370,367 | 332,164 | −38,203 |
| Collections including the final full GC | 21 | 18 | −3 |
| GC time through the final full collection | 163.80 ms | 117.99 ms | −45.81 ms |

Before the explicit final collection, ordinary Rails had spent 138.21 ms in 20 collections and the approved profile had spent 95.18 ms in 17 collections. RSS in the table was read after that final collection.

| Request-only median | Ordinary Rails | Approved profile |
| --- | ---: | ---: |
| Rails initialization | 1,267.37 ms | 801.00 ms |
| First request | 1.25 ms | 3.32 ms |
| Warm p95 / p99 | 13.46 / 16.88 ms | 11.54 / 15.32 ms |
| RSS after requests and full GC | 152.52 MiB | 139.39 MiB |

The 5 MiB memory gate passed for the request-only and full workloads. Shadow boot, pinned canary, approval, rollout patch application, production replay and disable-and-restart rollback passed. The approved request runs recorded zero unexpected events.

### What the canary approval covers

The rehearsal manifest set a minimum of **83 requests**. The pinned canary served **83 synthetic requests with zero unexpected events**. Approval used that request count. The manifest recorded no elapsed duration. The verifier's default sample threshold is one hour or 10,000 requests when the app supplies no overrides. [Canary sample rules](../../lib/rails_dependency_pruner/coverage_manifest.rb)

After approval, the same pinned profile served another 35,913 synthetic HTTP requests in nine fresh two-worker Puma clusters. Median peak server memory fell by 28.74 MiB on the longer workload. These results support a limited live canary. A wider rollout still needs the target release's traffic, background queue polling, external delivery and memory during worker replacement. [v0.5.0 cluster results and latency](production-puma-0.5.0.md) · [Rollout procedure](../rollout.md)

## Repeat with your app

The release verifier requires a local app checkout, a local Linux image containing its production bundle, and an app-specific reviewed workload. For the bytecode option the app's bundle must include Bootsnap. Keep your routes, hostnames, assertions, logs and raw profiles with your own app. The command below uses placeholder paths and the GC settings tested here. Set `--extra-requests` to the number of additional requests your workload makes outside the repeated list.

```sh
script/verify_app_release /path/to/app --linux-image app-release:local \
  --workload-dir /path/to/private-workload --extra-requests 3 \
  --runs 5 --request-rounds 10 \
  --gc-growth-factor 1.1 --gc-free-slots-goal-ratio 0.18 \
  --warm-router --cache-static-paths --precompiled-iseq --noop-railties
```

[Workload format and rehearsal procedure](../real-app-benchmark.md) · [Request-path comparison](reviewed-request-paths.md) · [Read-only code cache](precompiled-rails-boot.md) · [No-op railtie eligibility](optional-railties.md) · [Object lifetime and RSS](object-lifetime-and-rss.md)

## What changed since v0.4.0?

Six fresh processes per released profile alternated in adjacent pairs. Each used the same deployment image with its own bundle-matched precompiled cache and ran 320 checked requests. Both approved profiles retained every framework. Boot and warmed allocations were effectively flat. The v0.5.0 process allocated **218 fewer objects** over initialization and traffic. The smaller ownership lookup accounts for 241 avoided allocations in isolation. Post-GC RSS differed by only 68 KiB. These numbers support a small startup allocation reduction. They give little reason to expect an RSS improvement over v0.4.0 on this workload. [Ownership lookup experiment](object-lifetime-and-rss.md#a-smaller-object-graph-during-profile-loading)

| Per-process median | v0.4.0 | v0.5.0 |
| --- | ---: | ---: |
| Initialization | 563.59 ms | 563.46 ms |
| First request | 2.51 ms | 2.54 ms |
| Allocations through initialization and 320 requests | 1,138,604 | 1,138,386 |
| Allocations per warmed request | 1,802.46 | 1,802.46 |
| RSS after final GC | 155,772 KiB | 155,704 KiB |
| Natural collections / GC time | 20 / 110.81 ms | 20 / 110.50 ms |
| Warm p95 / p99 | 7.95 / 16.95 ms | 8.31 / 16.69 ms |

## Full workload samples

Each row shows neighboring ordinary and production processes. Run order reverses in alternating pairs. Memory was read from the Linux process after a final full collection.

| Pair | Ordinary RSS KiB | Production RSS KiB | Ordinary live slots | Production live slots |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 165,232 | 150,272 | 370,368 | 332,166 |
| 2 | 163,880 | 150,336 | 370,367 | 332,166 |
| 3 | 165,352 | 150,240 | 370,372 | 332,164 |
| 4 | 164,832 | 150,224 | 370,367 | 332,163 |
| 5 | 164,232 | 150,248 | 370,366 | 332,164 |
