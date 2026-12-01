# What stays in a warm Rails worker?

**The worker allocated about 3.9 million objects over 2,016 more responses, while its post-GC live slot count grew by a median of 48.** Across eight traced workers, Active Record models and the Ruby objects reachable only through those models accounted for at most 38 KiB per worker at response 2,048. Compiled templates and their unbound forms accounted for about 23 KiB. RSS still grew as workers served more requests. This puts a small upper limit on the opportunity from clearing those object groups in this workload. [Earlier first-request trace](worker-memory-ownership.md) · [Puma worker replacement under concurrent traffic](rails-worker-replacement.md)

## What did we run?

Seven diagnostic modes each started two fresh preloaded Puma 8.0.5 clusters with two workers. They used the same approved v0.5.1 profile, Ruby 4.0.10, Rails 8.1.4.1, Linux arm64, YJIT off, jemalloc 5.3.0 and fixed Ruby heap settings. The release image included the earlier on-demand dependency changes. One observer sent sequential synthetic HTTP requests over eight reviewed paths. Each cluster handled 5,121 checked requests. All **71,694 responses** across 14 clusters produced the same per-workload signature, and every master and worker reported its expected profile with zero unexpected events. Each measurement at 32, 512 or 2,048 counts completed responses **per worker**. [Custom image and GC settings](on-demand-lexers-and-parsers.md) · [Cluster verifier](../../script/verify_puma_peak)

| Mode and purpose | Final worker RSS | Peak server cgroup |
| --- | ---: | ---: |
| Control, ordinary approved server | 102.26 MiB | 169.29 MiB |
| Natural memory checkpoints | 102.61 MiB | 171.11 MiB |
| Full GC at three checkpoints | 100.15 MiB | 165.85 MiB |
| Count Rails rendering and instantiation events | 101.73 MiB | 167.64 MiB |
| Track a sample of records and buffers with weak references | 101.40 MiB | 167.56 MiB |
| Trace allocations from response 32 and dump two heaps | 104.42 MiB | 498.45 MiB |
| Trace allocations from response 512 and dump two heaps | 105.13 MiB | 504.13 MiB |

Final RSS is the median across four workers per mode after the cluster finished traffic. Cgroup peak is the median across two boots and includes memory charged while writing the dumps. For capacity planning, use the control and the separate concurrent workload. A heap dump makes the server's measured peak much larger. [Concurrent traffic and worker overlap](rails-worker-replacement.md) · [Linux cgroup accounting](https://docs.kernel.org/admin-guide/cgroup-v2.html#memory-interface-files)

## What grew between responses 32 and 2,048?

The memory-only mode read Linux page accounting, Ruby heap statistics and jemalloc counters without forcing GC. A separate mode forced a full GC at each checkpoint. The two had distinct workers. Values below are medians across four workers per mode. [Worker recorder](../../script/warm_worker_memory.rb) · [Ruby heap statistics](https://docs.ruby-lang.org/en/4.0/GC.html#method-c-stat)

| Responses per worker | Natural RSS | Natural private dirty | jemalloc allocated, natural | RSS after forced GC | Live slots after forced GC | Free slots after forced GC |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 32 | 93.14 MiB | 34.97 MiB | 85.79 MiB | 92.53 MiB | 270,441 | 12,840 |
| 512 | 97.46 MiB | 39.53 MiB | 79.09 MiB | 95.68 MiB | 270,412 | 16,430 |
| 2,048 | 101.64 MiB | 44.24 MiB | 81.84 MiB | 98.04 MiB | 270,488 | 29,103 |

Pairing the same PID at both endpoints, natural RSS grew **8.80 MiB**, private dirty grew **8.96 MiB**, and jemalloc's allocated bytes fell **3.75 MiB**. Each worker held the same 1,961 loaded feature files throughout. The median worker allocated **3,904,122** Ruby objects over the interval. In the forced-GC group, median paired RSS still grew **5.22 MiB**, live slots grew **47.5**, free slots grew **16,527** and the allocated page count grew **23**. Median paired changes can differ from subtracting the checkpoint medians. These figures are consistent with a busier heap retaining pages and workers writing inherited pages. Isolating fragmentation, native mappings and copy-on-write would require additional measurements. [jemalloc statistics](https://jemalloc.net/jemalloc.3.html#stats.allocated) · [Linux RSS and private dirty pages](https://docs.kernel.org/filesystems/proc.html)

## Was Rails rendering or instantiating records?

The notification-only mode counted events between responses 32 and 2,048 in each worker. Over those **8,064 responses** the four workers reported **6,052 template renders, 29,283 partial renders, 5,043 layout renders and 3,036 Active Record instantiation events** covering 3,036 result rows. Collection-render events totaled zero. Event counts include nested rendering. A result-row count can differ from the number of distinct model instances. The existing Rails memory store held two entries and accounted for 2,906 bytes at every measured checkpoint. [Rails activity probe](../../script/rails_warm_activity.rb) · [Active Support instrumentation](https://guides.rubyonrails.org/active_support_instrumentation.html)

In the separate cohort mode, each of four workers sampled the first 128 distinct records observed returning from Active Record initialization inside an instantiation event, and 128 Action View output buffers initialized inside rendering events. Weak references allowed ordinary collection. After the full GC at response 512, **zero of 512 sampled records and zero of 512 sampled buffers** remained. The final checkpoint saw the same result. This checks the lifetime of those sampled instances. The full heap measurements below also include other instances that existed before sampling or were created later. [Ruby weak maps](https://docs.ruby-lang.org/en/4.0/ObjectSpace/WeakMap.html)

## Which live objects actually retained data?

Separate full-GC heap pairs covered responses 32–2,048 and 512–2,048. Each window had four workers, for **16 heap snapshots**. Each comparison uses counts and byte totals for one PID within its boot. The reader classifies models, views, templates and buffers by following Ruby's dumped class and superclass pointers through subclasses, singleton classes and included modules. It keeps class identity separate from the source line where Ruby allocated an object. [Aggregate reader](../../script/summarize_warm_worker_heap)

| Group at response 2,048 | Instances per worker | Bytes dependent on the group across the eight end heaps |
| --- | ---: | ---: |
| Active Record model instances | 6–8 | 28,160–38,912 B |
| Action View templates and unbound templates | 16 + 15 | 23,119 B |
| Action View lookup contexts | 5–7 | 1,960–2,952 B |
| Action View output and streaming buffers | 1 | 80 B |
| Active Support safe strings, including backing data | 6–9 | 33,171–131,715 B |

To compute dependent bytes, the reader first marks everything reachable from the roots recorded by CRuby. It then omits every instance in one group and marks again. It sums the shallow sizes of objects that have lost **every observed path** from a root. This includes nested record attributes, arrays and backing strings reachable only through the group. A payload that remains reachable through a distinct owner stays outside that group's total. The individual group totals can overlap. The original traversal reached **99.90% of dumped objects**. Native allocations outside ObjectSpace, unreported graph edges, cache growth with additional input diversity and transient peaks between checkpoints remain outside this estimate. [Ruby ObjectSpace](https://docs.ruby-lang.org/en/4.0/ObjectSpace.html)

The 16 templates and 15 unbound templates were already present at the start of each trace. A path through an Action View resolver and its cache led to a bound template. In contrast, the largest traced strings included 32,808-byte objects with a Ruby fiber or a safe string as their direct referrer. Preserving an output-buffer wrapper and preserving its rendered text can have different owners. Each reported root path is one observed route to an object. Only the repeated whole-graph traversal checks for other routes.

| Interval | Newly allocated objects still live after GC, median | Their shallow size | Paired whole-heap growth | Paired growth after subtracting the tracer object |
| --- | ---: | ---: | ---: | ---: |
| 32–2,048 | 966.5 | 230,116 B | 2,258,552 B | **16,297 B** |
| 512–2,048 | 1,048 | 341,524 B | 2,267,753 B | **113,057 B** |

The dominant growing object was CRuby's own allocation tracer, `ObjectTracing/allocation_info_tracer`. In **each** four-worker group it occupied 2,154,696 bytes in three end heaps and 4,251,848 bytes in the fourth. It was absent from the start dumps. The last column subtracts that one measured object from each worker before taking the paired median. Other diagnostic overhead can remain. Shallow heap growth also includes pre-existing objects that changed size and earlier objects that were freed. [CRuby allocation tracing implementation](https://github.com/ruby/ruby/blob/v4.0.10/ext/objspace/object_tracing.c)

## Reproduce the comparison

Use an approved Linux rehearsal with representative requests and a local observer image. Keep the same server image, workload, allocator and VM settings in every mode. The runs below use eight reviewed paths. Increase the number of rotations if either worker fails to reach the last checkpoint. The retained modes write full private heaps, which can include data and credentials. Only aggregate outputs belong in shared research. [Prepare an approved rehearsal](100mb-rss.md#repeat-on-your-release)

```sh
for mode in control memory gc notifications cohorts retained late-retained; do
  script/verify_puma_peak /path/to/approved-rehearsal --warm-workers "$mode" \
    --observer-image ruby:4.0.10-slim --runs 2 --rounds 640 \
    --output "tmp/warm-workers/$mode"
done

script/summarize_warm_worker_heap tmp/warm-workers/retained/*/worker-*-32-heap.jsonl
script/summarize_warm_worker_heap tmp/warm-workers/retained/*/worker-*-2048-heap.jsonl
script/summarize_warm_worker_heap tmp/warm-workers/late-retained/*/worker-*-512-heap.jsonl
script/summarize_warm_worker_heap tmp/warm-workers/late-retained/*/worker-*-2048-heap.jsonl
```

For a next Rails optimization, measure the temporary work behind repeated partial rendering. Compare its allocation rate and private dirty growth with the unmodified renderer, then judge the outcome on ordinary concurrent traffic and worker replacement. The ownership results give little room for savings from evicting model instances or compiled templates on the reviewed request mix. [Worker replacement protocol](rails-worker-replacement.md)
