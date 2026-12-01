# How much can Rails save by deferring SQLite schema helpers?

**About half a MiB per process on the reviewed workload.** The candidate changed only Active Record 8.1.4.1. It kept the code for creating tables, dumping schemas and explaining SQLite query plans available on first use. Both sides used the same Ruby 4.0.10 Linux arm64 configuration, v0.5.0 pruner, approved profile options and earlier custom dependency image. All twelve Rails components stayed available. [Active Record patch, source analysis and compatibility checks](active-record-ddl-loading.md) · [Control image](on-demand-lexers-and-parsers.md)

## What did a single process save?

In the release rehearsal the control used **94.14 MiB** and the candidate used **93.49 MiB (98.03 MB)** after 83 requests, two jobs, tasks and a full GC. Each figure is the median of five fresh processes. We repeated the full workload in six alternating control/candidate pairs and followed it with a real schema dump. Each checkpoint used a full GC. These paired runs are the better estimate of the small difference.

| Median across six fresh pairs | Control | Active Record candidate |
| --- | ---: | ---: |
| RSS after the workload | 94.21 MiB | 93.66 MiB |
| Schema helper files loaded by that point | 7 | 0 |
| First schema dump | 14.90 ms | 15.90 ms |
| RSS after the dump | 95.17 MiB | 94.56 MiB |
| Schema helper files loaded after the dump | 7 | 3 |

The paired RSS savings before the dump, in run order, were 0.60, 0.04, 0.93, 1.02, −0.20 and 0.49 MiB. The median was **0.54 MiB**. Every dump produced the same schema digest. The standalone adapter checks separately exercised create, alter, rename, drop, foreign keys, query plans, explicit requires and concurrent constant access. Only SQLite was tested end to end. [Post-workload probe](../../script/rails_feature_loading/after_workload.rb) · [Adapter behavior checks](../../script/rails_feature_loading/check.rb)

## What happens when Puma replaces a worker?

Four alternating pairs of fresh, preloaded Puma 8.0.5 clusters served **82,440 checked HTTP requests**. Each cluster had two workers with six threads each and the same eight-client observer. After warm traffic, we sent `SIGTERM` to one worker while requests continued. We identified the worker on each response and disabled automatic client retries during replacement. All reviewed response signatures matched. All 32 server process reports had the expected profile and zero unexpected events. [Replacement probe](../../script/puma_replacement.rb)

```text
Master + two warm workers --> start second traffic window
                               |
                               +--> one worker drains and exits
                               +--> other worker keeps serving requests
                               +--> master forks replacement --> first response
```

| Median across four boots per image | Control | Active Record candidate |
| --- | ---: | ---: |
| Largest process RSS after replacement traffic | 103.78 MiB | 103.17 MiB |
| Replacement worker RSS at the end | 102.20 MiB | 101.37 MiB |
| Peak memory charged to the entire server cgroup | 175.12 MiB | 173.37 MiB |
| Signal to first checked response from the replacement | 78.11 ms | 91.37 ms |
| p99 latency during replacement | 36.69 ms | 36.77 ms |

Peak cgroup memory improved in three of four pairs. Requests ran for short windows on one host. The replacement's first-response times ranged from 31.56–112.43 ms on the control and 38.64–105.59 ms on the candidate. Sampling roughly every 20 ms observed one master and two workers. Deployments that overlap two generations of masters need a separate measurement. Every busy worker still exceeded **100 MB (95.37 MiB)**. The candidate is an experiment for a pinned image. [Production checklist](../production-readiness.md) · [Linux cgroup peak accounting](https://docs.kernel.org/admin-guide/cgroup-v2.html#memory-interface-files)

## Repeat the comparison

Build the candidate from a disposable copy of the control image and apply the linked Rails patch. Use the same release verification command and workload for both, giving each a fresh output directory. In separate prepared processes, run the schema dump probe with the tested profile, cache and VM settings. Compare the output digests and RSS for each matched pair. [Patch and prerequisites](active-record-ddl-loading.md) · [Release verification command](100mb-rss.md#repeat-on-your-release)

```sh
# From the prepared app inside the Linux rehearsal
bundle exec ruby /path/to/pruner/script/rails_feature_loading/after_workload.rb tmp/pruner_workload.rb

# From the pruner checkout after both rehearsals have passed
script/verify_puma_peak tmp/control-rehearsal --compare-rehearsal tmp/ddl-rehearsal \
  --replace-worker --runs 4 --rounds 80 --observer-image ruby:4.0.10-slim \
  --output tmp/rails-worker-replacement
```

## What should we investigate next in Rails?

**Test whether generating model attribute methods before Puma forks reduces worker memory.** In a separate diagnostic we traced successful calls to Active Record's `define_attribute_methods` through the full workload. In each of four fresh processes (two per image), Rails finished boot with zero loaded descendants of `ActiveRecord::Base`. After boot, two models generated **343 methods** in their attribute-method modules. This count establishes a repeated piece of work. It gives no estimate of reclaimable RSS. Repeat with `bundle exec ruby /path/to/pruner/script/rails_feature_loading/attribute_generation.rb tmp/pruner_workload.rb` inside the prepared app. [Aggregate method-generation probe](../../script/rails_feature_loading/attribute_generation.rb)

Compare three master configurations with the same database schema. First, keep today's lazy loading. Second, load the two reviewed model classes before fork. Third, also generate their attribute methods before fork. Measure worker private dirty memory, whole-server peak and first-request latency during replacement, including any cost to readiness or opening database connections. Sharing a page can benefit the server while that page still counts in each worker's RSS. [Rails' existing attribute-method warmup](https://github.com/rails/rails/blob/v8.1.4.1/activerecord/lib/active_record/railtie.rb) · [Worker memory trace](worker-memory-ownership.md)

Two smaller candidates can wait. Deferring Action View's date selector and Action Dispatch's route inspector each saved about 0.1 MiB of shallow Ruby object storage, with RSS differences in both directions. The Active Support delegation trace also put a bound on a possible native rewrite. The generator's surviving objects accounted for about 1.46 MiB of shallow size across separate boot and early-request traces, and sharing one implementation changed method reflection. [View and route-inspector measurement](view-and-inspector-loading.md) · [Delegation measurements and Spinel implications](active-record-ddl-loading.md#would-sharing-active-supports-delegate-code-save-more)
