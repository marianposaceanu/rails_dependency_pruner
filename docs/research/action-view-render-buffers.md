# Can a smaller Action View buffer reduce worker RSS?

**Keep the stock Action View renderer for the 100 MB goal.** An initial buffer sized from recent renders saved about 1.9 KiB of temporary Rails object storage per request on this workload. Across four matched pairs under concurrent traffic, the largest process finished at **104.50 MiB** with the control and **104.65 MiB** with the hint. The patch is available for reproducing the experiment. [Warm worker retention](warm-worker-retention.md) · [Earlier custom image](on-demand-lexers-and-parsers.md)

## What allocated during a render?

After 32 warmup requests, we replayed eight reviewed GETs with GC paused in an isolated Rails process. We traced allocations during those eight requests, then took another snapshot after full GC. Three fresh control processes produced the same totals before collection. The largest single Rails allocation site was the call to `super` in `ActiveSupport::SafeBuffer#initialize`. CRuby attributed **188 frozen backing strings and 320,912 bytes** to that line per rotation. None survived the full GC in the three runs. [Allocation census](../../script/rails_warm_render/rotation.rb) · [Rails SafeBuffer implementation](https://github.com/rails/rails/blob/v8.1.4.1/activesupport/lib/active_support/core_ext/string/output_safety.rb)

| Rails source gem | Shallow bytes attributed to new objects across eight requests, before full GC |
| --- | ---: |
| Active Support | 483,662 |
| Action Pack, including Action Dispatch | 218,787 |
| Action View | 193,174 |
| Active Record, including Arel | 87,648 |
| Active Model | 3,304 |

Shallow size is the memory CRuby reports for each object's storage. It includes a string's owned backing allocation where available. In a separate dump of the same rotation, each of the four largest backing strings (32,808 bytes apiece) had three direct referrers, including an Action View string and a Rack string. The rendered bytes already had multiple readers. Across the 44 strings with external storage, the unused portion of their capacity was about **55 KiB per rotation**. We tested whether some of this temporary slack could be avoided while preserving HTML escaping and Ruby's existing copy-on-write sharing. [Action View output buffers](https://github.com/rails/rails/blob/v8.1.4.1/actionview/lib/action_view/buffers.rb) · [Ruby ObjectSpace accounting](https://docs.ruby-lang.org/en/4.0/ObjectSpace.html)

## What did we change?

```text
Render a template --> caller supplied a buffer? --> yes --> use it as usual
                               |
                               no
                               v
                      make a fresh output buffer
                               |
             two recent sizes in the same 256-byte bucket?
                       |                        |
                      yes                       no
                       |                        |
            reserve estimated capacity          |
                       +-----------+------------+
                                   v
                         render and return HTML
```

In the experimental Rails 8.1.4.1 image, a compiled template remembers a size bucket and a capacity estimate for its own buffer. Only outputs of 1–16 KiB qualify. After two eligible sizes in the same bucket, the next render reserves space on its fresh empty string. The estimate adds one eighth of the last size and rounds up to 256 bytes. For a mutable template, an output outside the eligible range clears the hint. A frozen compiled template keeps its last setting. Each render still owns its mutable buffer. The candidate stores two small numbers per participating template and keeps no response text. [Version-pinned patch](../../script/rails_warm_render/rails-8.1.4.1.patch) · [Upstream template rendering](https://github.com/rails/rails/blob/v8.1.4.1/actionview/lib/action_view/template.rb)

## Did the hint change real renders?

Yes. The same eight requests made 39 calls to `ActionView::Template#render`. In a separate method trace, **17 used the hint**. In three fresh processes per image, the allocation census found the following median sizes. A sudden change in output length can still use the previous estimate for one request. The buffer can grow normally if it needs more space.

| One measured eight-request rotation | Control | With the hint |
| --- | ---: | ---: |
| Backing strings at the SafeBuffer allocation site | 188 | 188 |
| Shallow bytes at that site before GC | 320,912 | 299,937 |
| Objects attributed to the five Rails gems before GC | 8,517 | 8,551 |
| Shallow bytes attributed to those gems before GC | 986,535 | 971,000 |
| Backing strings from that site still live after full GC | 0 | 0 |

The hint saved **20,975 bytes** at the backing-string site. The reservation call itself allocated 34 additional objects totaling 5,440 bytes. Across the five gems the net median saving was **15,535 bytes per eight requests**, about 1.9 KiB per request. GC was paused to make the temporary objects countable. This census measures their size at the end of one rotation and cannot capture every intermediate string capacity or predict how many pages stay resident.

The stock and patched behavior probes produced the same digest on macOS and in the two Linux images for escaping, HTML-safe inputs, capture, caller-supplied buffers, edits to the returned and original strings, custom return values, template errors, frozen compiled templates and non-UTF-8 encodings. Eight threads shared a compiled template across 104 renders in each probe. The largest initial reservation in the fixture was 18,432 bytes. [Rendering behavior checks](../../script/rails_warm_render/check.rb)

## What happened under concurrent traffic?

We alternated four pairs of fresh, preloaded Puma clusters. Each used two six-thread workers and an eight-client observer in a separate cgroup. Both images used CRuby 4.0.10, Rails 8.1.4.1, Puma 8.0.5, the same committed application and gem source, allocator, VM settings, dependency-loading changes and eight reviewed paths. YJIT was off. Each release had its own verified profile. Each cluster handled 65 first and warmup requests and 10,240 timed requests. All **82,440 HTTP checks** passed, with matching status, redirect, content type and normalized visible text. All 24 master and worker reports had the expected profile with zero unexpected events. Timing runs used ordinary GC and had no Ruby allocation or rendering trace. [Puma workload](../../script/puma_workload.rb) · [Cluster verifier](../../script/verify_puma_peak)

| Steady traffic, medians across four boots per image | Control | With the hint | Median paired change |
| --- | ---: | ---: | ---: |
| Largest process RSS after traffic | 104.50 MiB | 104.65 MiB | +0.05 MiB |
| Mean RSS of the two workers after traffic | 104.19 MiB | 103.68 MiB | −0.30 MiB |
| Mean private dirty memory of the two workers | 46.68 MiB | 46.19 MiB | −0.48 MiB |
| Peak memory charged to the server cgroup | 177.23 MiB | 176.37 MiB | −0.50 MiB |
| Warm requests per second | 950 | 946 | +4 |
| Warm p99 latency | 33.12 ms | 32.83 ms | +0.05 ms |

Paired changes subtract the control from the candidate within each pair before taking the median. Mean worker RSS fell in all four pairs, by 0.05–0.98 MiB. The largest process RSS moved in both directions, from a 0.38 MiB saving to a 0.31 MiB increase. Every cluster exceeded the **95.37 MiB** per-process budget corresponding to 100 decimal MB. These are short, synthetic traffic windows on one Linux arm64 machine.

## What happened when Puma replaced a worker?

Four additional alternating pairs used the same releases. After warm traffic we signaled one worker to exit while the observer kept sending requests. All **82,440 HTTP checks** passed, including **40,960 during replacement**. All 32 process reports matched their profile with zero unexpected events. The largest process finished within **0.01 MiB** of the same median on the two images. The paired differences ranged from a 2.36 MiB saving to a 3.42 MiB increase. [Replacement probe](../../script/puma_replacement.rb)

| Worker replacement, medians across four boots per image | Control | With the hint | Median paired change |
| --- | ---: | ---: | ---: |
| Largest process RSS after replacement traffic | 103.71 MiB | 103.72 MiB | −0.03 MiB |
| Replacement worker RSS at the end | 102.17 MiB | 101.69 MiB | −0.48 MiB |
| Peak memory charged to the server cgroup | 173.97 MiB | 172.83 MiB | +0.50 MiB |
| Signal to first checked response from the new worker | 63.64 ms | 88.95 ms | +3.68 ms |
| p99 latency during replacement | 34.93 ms | 35.57 ms | +0.56 ms |

## Repeat on a pinned release

Build the overlay against the pristine template file from Action View 8.1.4.1. The builder checks its SHA-256. Copy the generated `lib/action_view/template.rb` over the matching file in a disposable copy of the control image. Repeat the same application release rehearsal with both images, including the same bytecode preparation. [Overlay builder](../../script/rails_warm_render/build.rb) · [Prepare the release and verify rollback](100mb-rss.md#repeat-on-your-release)

```sh
av=$(ruby -e 'print Gem::Specification.find_by_name("actionview","8.1.4.1").full_gem_path')
ruby script/rails_warm_render/build.rb "$av" tmp/render-overlay
ruby script/rails_warm_render/check.rb
ruby -I tmp/render-overlay/lib script/rails_warm_render/check.rb

# From each prepared app, with its approved profile and VM settings
bundle exec ruby /path/to/pruner/script/rails_warm_render/rotation.rb tmp/coverage.json
# Candidate only, in a separate process
bundle exec ruby /path/to/pruner/script/rails_warm_render/rotation.rb --count-hints tmp/coverage.json

# From the pruner checkout
script/verify_puma_peak tmp/control-rehearsal --compare-rehearsal tmp/render-rehearsal \
  --observer-image ruby:4.0.10-slim --runs 4 --rounds 160 --output tmp/render-traffic
script/verify_puma_peak tmp/control-rehearsal --compare-rehearsal tmp/render-rehearsal \
  --observer-image ruby:4.0.10-slim --replace-worker --runs 4 --rounds 80 \
  --output tmp/render-replacement
```

## What should we investigate next in Rails?

Measure how much of the worker's anonymous page growth comes from rendering a full **Action View response**. In a disposable Rails fixture, serve the same records through two actions with the same query, middleware and concurrency. Have one render the full template and the other return a prebuilt body with the same bytes and content type. Sample each worker's Linux memory mappings, Ruby heap pools and allocator statistics at matched request counts. If the full render dirties materially more memory, profile that render path. If the two arms track closely, investigate their shared request and database paths. [Anonymous memory and worker checkpoints](warm-worker-retention.md)
