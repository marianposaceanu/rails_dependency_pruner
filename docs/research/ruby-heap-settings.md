# Checking which Ruby heap settings took effect

CRuby 4.0.10 accepted the release rehearsal's heap growth factor of `1.1`. It ignored the requested free-slot goal of `0.18` because the default minimum was `0.20`. The effective goal stayed at `0.40`. Both sides of the historical comparisons ran with the same environment, so their measured RSS and latency still describe those runs. Credit the change in heap settings to the growth factor. [CRuby's defaults and bounds](https://github.com/ruby/ruby/blob/v4.0.10/gc/default/default.c) · [Earlier controlled comparison](../real-app-benchmark.md#linux-arm64)

| Requested minimum | Requested goal | Result from the release image |
| ---: | ---: | --- |
| Default `0.20` | `0.18` | Ignored. The minimum exceeds the goal. |
| `0.10` | `0.18` | Both accepted. |
| `0.03` | `0.08` | Both accepted. |

With YJIT on and the same growth factor of 1.1, the valid 0.10 minimum and 0.18 goal brought median RSS from 147.00 to 140.34 MiB on the approved profile. GC time through the final full collection rose from 116.74 to 150.60 ms. Each setting had five fresh profiled processes. [Matched workload and all five configurations](100mb-rss.md#what-saved-memory)

Run the target interpreter with warnings enabled to see what it accepted. A profile fingerprint records the environment strings supplied at startup. The interpreter makes its own decision about those values.

```sh
RUBY_GC_HEAP_GROWTH_FACTOR=1.1 \
RUBY_GC_HEAP_FREE_SLOTS_GOAL_RATIO=0.18 ruby -w -e 'exit'

RUBY_GC_HEAP_FREE_SLOTS_MIN_RATIO=0.10 \
RUBY_GC_HEAP_FREE_SLOTS_GOAL_RATIO=0.18 ruby -w -e 'exit'
```

The release verifier runs this check outside the timed processes. It prints ignored settings and saves Ruby's startup diagnostics in `gc-startup.log` and the `ruby_gc_startup_diagnostics` field in `run.json`. To test a smaller goal, pass both `--gc-free-slots-min-ratio` and `--gc-free-slots-goal-ratio` to the verifier. Changing the environment calls for a new profile and rehearsal. [Release verifier](../../script/verify_app_release)
