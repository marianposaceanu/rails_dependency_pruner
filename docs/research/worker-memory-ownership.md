# What stays in memory after the first HTTP requests?

Six fresh Puma workers used a median **94.19 MiB RSS** on entry to their first request. By the time each had served all eight reviewed request types, that had risen to **109.86 MiB**. A separate heap trace found the largest new object still reachable after GC was a **4 MiB table owned by CRuby**. The first dependency worth changing turned up earlier, at boot. Rouge, the syntax highlighter, accounted for 30,050 interned strings before the first request. [What changing Rouge and Rails saved](on-demand-lexers-and-parsers.md)

## What grew in the workers?

We preloaded the lower-memory v0.5.0 profile in Puma 8.0.5 on Linux arm64 with Ruby 4.0.10, Rails 8.1.4.1, YJIT off, jemalloc 5.3.0 and fixed GC settings. Three fresh two-worker clusters each served 129 checked HTTP requests. A sequential client rotated through eight request types. Routing between workers meant each worker saw all eight after 8–15 responses. We sampled at response body close so template rendering and body consumption were included. [Release settings](100mb-rss.md#repeat-on-your-release) · [Worker recorder](../../script/worker_memory.rb)

| Median across six workers | RSS | Private dirty | jemalloc allocated | jemalloc active | Live Ruby slots |
| --- | ---: | ---: | ---: | ---: | ---: |
| Immediately after fork | 89.56 MiB | 1.54 MiB | 71.29 MiB | 78.78 MiB | 309,684 |
| Entering the first request | 94.19 MiB | 5.49 MiB | 83.57 MiB | 90.75 MiB | 310,484 |
| First response closed | 94.64 MiB | 9.28 MiB | 87.26 MiB | 94.50 MiB | 312,171 |
| All eight request types seen | 109.86 MiB | 37.28 MiB | 101.12 MiB | 109.56 MiB | 333,517 |
| 32 responses closed | 111.44 MiB | 38.99 MiB | 101.10 MiB | 110.44 MiB | 335,076 |

Between the first response and full coverage, every worker loaded 86 feature files, including 26 from Active Record and 13 from Action View. From coverage through response 32, each worker loaded zero additional files. Private dirty memory includes inherited pages a worker wrote to after fork. jemalloc reports on its own allocations and active pages. These counters overlap with RSS. Adding their values would count some pages more than once. [Linux process accounting](https://docs.kernel.org/filesystems/proc.html) · [jemalloc statistics](https://jemalloc.net/jemalloc.3.html#stats.allocated)

## Who owns the largest surviving allocation?

Two further two-worker boots traced new Ruby allocations from the start of the first request. After response 32 we stopped tracing, ran a full GC, dumped the heap and followed direct references to the largest survivors. Each worker retained **21,047–21,142 traced objects**, totaling **8.43–8.51 MiB** of shallow object size. Allocation tracing and dumping the heap add memory, so the RSS table and the latency comparisons use separate processes. [Heap summarizer](../../script/summarize_worker_heap) · [Ruby ObjectSpace](https://docs.ruby-lang.org/en/4.0/ObjectSpace.html)

| Evidence | What it tells us |
| --- | --- |
| Four workers had a 4,194,416-byte `VM/concurrent_set`. Each had one direct referrer, `ROOT/vm`. | The VM retained the table. The allocation fired in Active Record in one worker and Action View in three. Rewriting the triggering Rails method would leave the VM table in place. |
| A separate stock boot dump contained 92,923 interned strings. Rouge accounted for 30,050 of them, about 1.97 MiB in string objects. | Loading lexer definitions populated a shared Ruby data structure before serving traffic. Rouge-attributed objects totaled 14.89 MiB of shallow size, including a VM table. Only changing the load and measuring RSS can establish the saving. |
| Four workers using the on-demand Rouge catalogue retained about 4.40–4.45 MiB of traced objects over the same interval. Their largest VM set was about 2 MiB. | The larger table disappeared in all four replays. CRuby uses this table type for interned strings and symbols. Distinguishing the two would require instrumenting CRuby. |

This pointed to loading fewer lexer definitions. The earlier Spinel build compiled a frequently executed method but kept its Ruby objects and added a native extension. The data here identify a larger source of resident memory that we can avoid loading altogether. [CRuby concurrent set](https://github.com/ruby/ruby/blob/v4.0.10/concurrent_set.c) · [Ruby strings](https://github.com/ruby/ruby/blob/v4.0.10/string.c) · [Ruby symbols](https://github.com/ruby/ruby/blob/v4.0.10/symbol.c) · [Spinel measurements](spinel-template-path.md)

## How much speed does YJIT buy on the same small heap?

We repeated the uninstrumented server test separately, changing YJIT alone in both Ruby startup and Rails configuration. Both sides used the same jemalloc settings, heap growth factor 1.03, free-slot minimum 0.03 and goal 0.08. Each boot used two preloaded workers, six threads per worker and the same eight-client observer. Four alternating pairs served 10,305 checked HTTP requests per boot, **82,440 total**. Every reviewed response matched and all 24 server processes reported the expected profile with zero unexpected events. [Puma verifier](../../script/verify_puma_peak) · [Ruby YJIT](https://docs.ruby-lang.org/en/4.0/jit/yjit_md.html)

| Median per setting | YJIT off | YJIT on |
| --- | ---: | ---: |
| Warm requests per second | 949.46 | **1,150.68** |
| Warm p99 latency | 33.47 ms | **28.60 ms** |
| Largest process RSS after traffic | **122.29 MiB** | 154.83 MiB |
| Peak memory charged to the server cgroup | **201.57 MiB** | 277.10 MiB |
| Single-process RSS after requests, jobs, tasks and full GC | **112.96 MiB** | 141.48 MiB |

On this host YJIT bought **21.2% more throughput** and cost **32.54 MiB** in the largest process after traffic. The single-process row comes from five fresh full workloads per side. With YJIT on the profile saved 13.64 MiB against ordinary Rails in the request-only check, but just 2.82 MiB over the full workload. That missed the 5 MiB full-workload savings goal. [Earlier comparison that changed the allocator and GC as well](100mb-rss.md#what-did-it-cost-under-http-traffic)

## Repeat the traces

Start with an approved Linux rehearsal. Use the same observer image across all configurations. Each command needs a fresh output directory. The retained mode writes full process heaps that can contain application strings, paths and credentials. Keep them private and publish aggregate measurements only. [Prepare a rehearsal](100mb-rss.md#repeat-on-your-release)

```sh
script/verify_puma_peak tmp/memory-rehearsal --trace-workers memory \
  --observer-image ruby:4.0.10-slim --runs 3 --rounds 16 --output tmp/worker-stages
script/verify_puma_peak tmp/memory-rehearsal --trace-workers retained \
  --observer-image ruby:4.0.10-slim --runs 2 --rounds 16 --output tmp/worker-heaps
script/summarize_worker_heap tmp/worker-heaps/*/worker-*-heap.jsonl
```

For the YJIT comparison, build a second rehearsal with `RUBY_YJIT_ENABLE=1` and Rails YJIT enabled. Keep the allocator, heap settings, app revision apart from the YJIT setting, work and observer the same. The release report records the effective `workload_yjit_enabled` value.

```sh
script/verify_puma_peak tmp/memory-rehearsal --compare-rehearsal tmp/yjit-rehearsal \
  --observer-image ruby:4.0.10-slim --runs 4 --rounds 160 --output tmp/yjit-clusters
```
