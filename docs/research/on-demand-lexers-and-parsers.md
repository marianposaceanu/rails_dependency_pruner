# Can on-demand lexers and Rails parsers fit a process in 100 MB?

**Yes for the rehearsed single-process workload.** A custom image loaded a small set of Rouge syntax lexers and deferred three Rails source-analysis features. It reached **94.14 MiB (98.72 MB)** after 83 requests, two jobs, tasks and a full GC. All five fresh runs finished below 100,000,000 bytes (95.37 MiB). Concurrent HTTP traffic and cold features have separate measurements below. The experiment uses Rouge 5.1.0 and Rails 8.1.4.1 on Ruby 4.0.10, Linux arm64. The released pruner is v0.5.0. [What led us to Rouge](worker-memory-ownership.md) · [Released configuration](release-0.5.0.md)

## What saved the memory?

Each row uses the same lower-memory Ruby settings with YJIT off, jemalloc and the approved pruner profile. Each value is the median of five fresh processes. The complete workload checked eight request types ten times, three additional authenticated requests, background jobs and tasks. All twelve Rails components stayed available. [Exact allocator and GC settings](100mb-rss.md#repeat-on-your-release)

| How dependencies loaded | RSS after boot | RSS after full workload and GC |
| --- | ---: | ---: |
| Stock Rouge and Rails | 99.45 MiB | 112.96 MiB |
| Entire Rouge gem deferred to first use | 83.94 MiB | 112.23 MiB |
| On-demand Rouge catalogue only | 86.40 MiB | 97.95 MiB |
| Three Rails parser entry points deferred, stock Rouge | 95.04 MiB | 108.77 MiB |
| On-demand Rouge and all three Rails changes | **82.48 MiB** | **94.14 MiB** |

Simply deferring the whole highlighter saved 15.51 MiB at boot. The workload called it 21 times, so most of that saving disappeared. The on-demand catalogue alone saved **15.01 MiB** after the workload. Deferring the three Rails entry points saved a further **3.80 MiB** with the catalogue already in place. The five combined samples in run order were **94.39, 94.05, 94.15, 94.02 and 94.14 MiB**. Ordinary Rails on that same patched image finished at **106.11 MiB**. The approved pruner profile saved **11.96 MiB** against that within-image baseline. Savings across rows include the dependency changes. [Release verifier](../../script/verify_app_release)

### How the Rouge catalogue works

```text
Boot              load Ruby and plain-text lexers plus Rouge prerequisites
Named warm lexer  look up the registered lexer --> highlight immediately
Cold tag, guess,
list or plugin    load the full catalogue in stock order --> perform lookup
```

Stock Rouge loads 237 lexer files on require. The candidate starts with six, including four upstream prerequisites. The builder indexes constants and registry order from a pristine installation. Direct references to other lexer constants can autoload their original files. Asking for an unfamiliar tag, listing the catalogue, guessing a language or registering a plugin restores the full registry. This preserves the order Rouge uses to resolve lookups. [Upstream loader](https://github.com/rouge-ruby/rouge/blob/v5.1.0/lib/rouge.rb) · [Pinned overlay builder](../../script/rouge_catalog/build.rb) · [Lookup implementation](../../script/rouge_catalog/pruner_catalog.rb)

In fresh processes we compared tags, aliases, metadata, registry order, direct constants, plugin registration, language guessing, embedded languages and 16 concurrent lookups. All **234 bundled lexer demos** produced the same token types and byte content as stock. The named warm lookups kept the file count at six. Rendering a previously unused language by tag exercised the full fallback. [Parity checks](../../script/rouge_catalog/check.rb)

### Why three Rails changes were necessary

```text
Rails boot          register three Ruby autoloads

First use           render dependencies with Ruby parser --+
                    select tests by line ------------------+--> load Prism
                    access source annotations -------------+    once
```

A stock-workload trace recorded zero calls to `Prism.parse` and `Prism.parse_file`, although Rails had required the library. Deferring Action View's render parser exposed a second eager require from the Rails test runner. Deferring both exposed a third from application configuration for `rails notes`. Changing just the first two with the Rouge candidate left RSS at **98.02 MiB**. Ruby autoload at all three entry points lets the original code load when needed. Setting `config.annotations` at boot or choosing a Ruby parser can bring that cost forward in another app. [Action View dependency tracker](https://github.com/rails/rails/blob/v8.1.4.1/actionview/lib/action_view/dependency_tracker.rb) · [Rails test runner](https://github.com/rails/rails/blob/v8.1.4.1/railties/lib/rails/test_unit/runner.rb) · [Rails application configuration](https://github.com/rails/rails/blob/v8.1.4.1/railties/lib/rails/application/configuration.rb)

Stock and patched Rails matched on six ERB and six Ruby dependency cases, test selection by line and range, standard and custom annotation tags, invalid Ruby source, explicit requires and 12 concurrent first uses. With the patch the ERB tracker completed without loading Prism. The Ruby tracker, line filters and annotation access each loaded it on demand. We measured the Ruby-visible `prism.rb` library via `$LOADED_FEATURES`. CRuby used its usual parser throughout. [Three-file patch](../../script/rails_parser_loading/rails-8.1.4.1.patch) · [Parser parity checks](../../script/rails_parser_loading/check.rb)

We also ran both Rails commands in disposable app copies with regular boot. On both images, `bin/rails notes -a PRUNERCHECK` found an annotated Ruby fixture. Given a two-test `ActiveSupport::TestCase`, `bin/rails test test/source_loading_example_test.rb:4` ran exactly the selected test and passed one assertion.

## How much does a running Puma worker use?

Four alternating pairs of fresh, preloaded Puma 8.0.5 clusters compared the stock and combined images. Each used two workers, six threads per worker and the same eight-client observer. Each boot served 10,305 checked HTTP requests, including 10,240 in the timed window. Across **82,440 requests**, all reviewed responses matched. The expected profile and zero unexpected events were confirmed in every master and worker. [Cluster verifier](../../script/verify_puma_peak)

| Median across four boots per image | Stock dependencies | Combined image |
| --- | ---: | ---: |
| Largest process RSS after traffic | 122.69 MiB | **104.40 MiB** |
| Peak memory charged to the entire server cgroup | 200.69 MiB | **175.76 MiB** |
| Warm requests per second | 925.40 | 920.69 |
| Warm p99 latency | 33.81 ms | 34.23 ms |

The combined image saved **18.29 MiB** in the largest process after traffic and **24.93 MiB** in median cgroup peak. The eight individual candidate workers ended at **101.62–104.66 MiB**, all above the 95.37 MiB target. The peak covers the whole server cgroup, including the master and both workers. RSS counts shared pages in each process that maps them. Short timed windows on one host make the small throughput and latency differences uncertain. [Linux cgroup memory accounting](https://docs.kernel.org/admin-guide/cgroup-v2.html#memory-interface-files)

## What happens on the first cold request?

Six fresh pairs alternated the stock and combined images. After the same complete workload, each process highlighted a Python snippet and then ran the real Ruby template dependency parser. We checked the highlighted HTML against a digest from stock and checked the partial dependency returned by Rails. Each memory checkpoint followed a full GC. The time column below measures the highlighting call itself, outside GC. [Cold-feature probe](../../script/rouge_catalog/fallbacks.rb)

| Median across six pairs | Stock dependencies | Combined image |
| --- | ---: | ---: |
| RSS after the reviewed workload | 112.74 MiB | **94.40 MiB** |
| Time to highlight the first Python snippet | 0.21 ms | **53.53 ms** |
| RSS after that highlight | 112.74 MiB | **108.06 MiB** |
| RSS after also using the Ruby render parser | 113.11 MiB | **113.36 MiB** |

On the combined image, the cold lookup increased the loaded lexer file count from six to 237 in all six processes. Prism's Ruby library loaded only at the subsequent parser call. Once both cold features ran, the median paired RSS difference was **0.11 MiB higher** on the candidate. A long-lived worker that eventually serves many languages or runs source analysis can spend most of its life near stock memory. Size a production canary for that behavior and its first-use latency. To roll back the dependency changes, redeploy the stock image and restart its workers. [Production readiness](../production-readiness.md)

One candidate for the syntax highlighter is to load a single named cold lexer and its prerequisites while keeping full-catalogue behavior for language guessing, enumeration and plugins. The Rails follow-up kept the highlighter fixed and measured Active Record's schema helpers through worker replacement. [Stock lookup and registry](https://github.com/rouge-ruby/rouge/blob/v5.1.0/lib/rouge/lexer.rb) · [Rails-only follow-up](rails-worker-replacement.md)

## Reproduce the comparison

The research scripts live in the repository. Work in a disposable copy of the exact release dependencies. The Rouge builder checks the pristine Ruby source tree against its pinned SHA-256. The Rails patch paths are relative to the Rails source checkout at `v8.1.4.1`. For packaged gems, stage `actionview/lib` and `railties/lib` under those names, apply the patch there, then copy the three patched files back into their respective gem directories **in the candidate image**. Keep the unmodified image for comparison and rollback.

```sh
pruner_dir="$PWD"
ruby script/rouge_catalog/build.rb /path/to/pristine/rouge-5.1.0 tmp/rouge-overlay
cp -R tmp/rouge-overlay/lib/. /path/to/candidate/rouge-5.1.0/lib/

git -C /path/to/disposable/rails apply --check \
  "$pruner_dir/script/rails_parser_loading/rails-8.1.4.1.patch"
git -C /path/to/disposable/rails apply \
  "$pruner_dir/script/rails_parser_loading/rails-8.1.4.1.patch"
```

Run the parity probes from the stock and candidate bundles in fresh processes. Compare `checks` and `digest` for each mode, then inspect the reported lexer counts and Prism load state. An unchanged lockfile can describe both images because these experiments change dependency files in place. Record the image digest with your results and rebuild the Bootsnap cache from each image's own files. [Read-only bytecode cache](precompiled-rails-boot.md)

```sh
for mode in warm lookup constants registration threads all; do
  bundle exec ruby "$pruner_dir/script/rouge_catalog/check.rb" "$mode"
done
for mode in erb ruby lines notes explicit threads; do
  bundle exec ruby "$pruner_dir/script/rails_parser_loading/check.rb" "$mode"
done
```

Run the same release verification command for the stock and candidate images. Give each a fresh output directory and keep the private workload, VM settings, observer and request counts fixed. In a separate fresh approved process, the cold probe loads the prepared workload, verifies Python highlighting against a stock HTML digest, then invokes Rails' Ruby render parser. [Single-process rehearsal command](100mb-rss.md#repeat-on-your-release) · [Cold probe](../../script/rouge_catalog/fallbacks.rb)

```sh
script/verify_puma_peak tmp/stock-rehearsal --compare-rehearsal tmp/candidate-rehearsal \
  --observer-image ruby:4.0.10-slim --runs 4 --rounds 160 --output tmp/catalogue-clusters

# Inside the prepared app with the approved profile and its measured VM settings
bundle exec ruby "$pruner_dir/script/rouge_catalog/fallbacks.rb" tmp/pruner_workload.rb
```
