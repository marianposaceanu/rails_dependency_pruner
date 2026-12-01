# Reducing resident memory in an object-oriented Ruby app

A common allocation and a large resident object suggest different changes. A filename recreated on every request adds allocation and GC work. A routing table held by the application for its lifetime can be worth building once in a preloaded master so workers share its pages. A per-user cache can keep growing as traffic reaches new users.

| What grows? | What to measure | An experiment to run |
| --- | --- | --- |
| Temporary wrappers, strings or arrays | Allocations per warmed request and natural GC time | Attribute one warmed pass with ObjectSpace. Remove repeated construction and rerun timing with tracing off. |
| A long-lived object graph | Post-GC live slots by size pool, retained references, and the number of distinct keys | Change the cardinality or lifetime of the owner. Measure again at the same workload phase and input size. |
| Private pages after forking | Whole-cluster PSS and per-worker `Private_Dirty` before and after traffic | Build bounded, read-mostly data in the master before workers fork. Compare at the same worker count and concurrency. |
| RSS after objects become unreachable | Live slots, eden pages and free slots per pool alongside process RSS | Compare after a full collection. Partially occupied pages and native or JIT memory can keep RSS high. |

## From object counts to resident pages

Mitchell and Sevitsky studied how memory use scales with the amount of application data. An object graph can spend a substantial fraction of its memory on representation. Following references back to their owner helps distinguish an index that pays for itself from multiple copies of the same data. In this gem, the coverage manifest provides a natural bound for reusable static filenames. Incoming requests never add keys. [OOPSLA paper](https://research.ibm.com/publications/the-causes-of-bloat-the-limits-of-health)

CRuby places differently sized objects into separate heap pools. Removing a large number of temporary strings can lower allocation rates while leaving most pages occupied by other objects. `GC.stat_heap` exposes per-pool counters. Linux `smaps_rollup` measures what the process actually keeps resident and how much is shared. [CRuby heap statistics](https://docs.ruby-lang.org/en/4.0/GC.html#method-c-stat_heap) · [Ruby variable-width allocation](https://shopify.engineering/ruby-variable-width-allocation) · [Linux process accounting](https://docs.kernel.org/filesystems/proc.html)

The Mesh allocator research shows how physical-page placement affects memory use even with the same live C/C++ objects. Its speed and footprint results apply to the allocator studied. For a Ruby process, compare the live object counts with the measured page and RSS changes before attributing a saving to fragmentation. [PLDI paper](https://people.cs.umass.edu/~mcgregor/papers/19-pldi.pdf)

## A measured Rails example

On CRuby 4.0.10 and Rails 8.1.4.1, warming the router in a preloaded Puma master brought median first-request latency from 12.41 to 3.48 ms across six paired cluster starts. Whole-cluster PSS after traffic moved from 360.97 to 360.51 MiB and the workers took 15 ms longer to reach readiness. The defensible reason to use this warmup is the observed first-request improvement. [Method and samples](ruby-performance.md#what-changes-in-a-real-puma-cluster)

## A smaller object graph during profile loading

At startup the pruner reads ownership evidence for each require path. The earlier implementation grouped the evidence into one array per path, then scanned each group to produce a single yes/no decision. v0.5.0 records the decision as each ownership record arrives. A path stays eligible if any owner was pruned or unknown. Paths absent from the ownership table keep their previous behavior.

On a frozen release profile with 240 paths and 240 ownership records, the two implementations returned identical lists. On CRuby 4.0.10 on macOS arm64, allocations per selection fell from **246 to 5**. Median time fell from **48.84 to 38.17 microseconds**. Each variant ran 1,000 selections per sample in six alternating samples. Both used frozen string literals. Further tests cover several owners of one path, missing provenance and retained frameworks. This is a one-time reduction of 241 temporary objects at process startup. The timed loop provides no independent estimate of RSS savings. [Boot implementation](../../lib/rails_dependency_pruner/early_boot.rb)
