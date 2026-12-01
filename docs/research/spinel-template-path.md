# Compiling a Rails template helper with Spinel

**The native helper increased whole-process RSS in all 12 matched comparisons.** With YJIT enabled it added a median **0.61 MiB** against the same loader running Ruby. On the lower-memory configuration it added **0.76 MiB**. The gem ships the Rails implementation. The experiment is reproducible from this repository. [Build, behavior checks and workload driver](../../script/spinel_template_path)

## Why this method?

`ActionView::TemplatePath.virtual` joins a name, a prefix and a partial flag into a virtual template path. For example, `("card", "items", true)` produces `"items/_card"`. Its definition is byte-for-byte identical in Rails 8.0.5.2 and 8.1.4.1. It ran 671 times through boot, requests, jobs and tasks in the measured workload. Those properties let us test real Rails calls with a small, auditable native interface. [Rails 8.0.5.2 source](https://github.com/rails/rails/blob/v8.0.5.2/actionview/lib/action_view/template_path.rb) · [Rails 8.1.4.1 source](https://github.com/rails/rails/blob/v8.1.4.1/actionview/lib/action_view/template_path.rb)

```text
Build image                                   Rails process
Rails method --> Spinel --> native extension --> load on first Action View use

Template lookup --> plain UTF-8 strings and Boolean? -- yes --> native method
                                                    |
                                                    +-- no ---> Rails method
```

The builder checks the method's source digest, asks Spinel to generate C and a CRuby extension shim, and links them with Spinel's runtime. The resulting Linux arm64 shared object was 402,432 bytes on disk. Only that file and the research probe went into the comparison container. Spinel copies strings across the extension boundary. The guard preserves Ruby behavior for other encodings, string subclasses, per-object overrides and truthy non-Boolean flags. [Pinned Spinel release](https://github.com/matz/spinel/releases/tag/2026.11.29) · [Upstream extension interface](https://github.com/matz/spinel/blob/2026.11.29/docs/spin.md#extensions-a-ruby-kernel-compiled-into-a-cruby-native-extension)

## Behavior and memory

The oracle checked **560 input combinations** against Rails, comparing returned bytes, encoding, class, frozen state and exceptions. It covered Unicode, invalid UTF-8, embedded NULs, other encodings, subclass and singleton behavior. Four Ruby threads also completed 8,000 calls with the expected result. A separate traced workload counted **468 native calls and 203 Ruby fallbacks** in each configuration. The timed processes ran without tracing. [Oracle and call counter](../../script/spinel_template_path/probe.rb)

Each group booted four fresh processes in a rotating order from the same seeded app snapshot. Each process served 83 checked requests, ran two jobs and Rake tasks, then performed a full GC. The ordinary column disabled the pruner. The approved column used the pinned profile as released. The control added the experiment's load hook and kept the Ruby method. The native column used the same hook and installed the extension. All profiled runs checked the expected production pin and recorded zero unexpected events. The table shows median post-GC RSS in MiB on Linux arm64, CRuby 4.0.10 and Rails 8.1.4.1.

| Server configuration | Groups | Ordinary Rails | Approved | Hook + Ruby | Hook + native | Paired native change |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Released VM settings, YJIT on | 8 | 156.78 | 147.74 | 150.39 | 151.01 | +0.61 MiB |
| Lower-memory settings, YJIT off | 4 | 125.54 | 113.13 | 113.30 | 114.16 | +0.76 MiB |

The last column is the median of each group's native RSS minus its matched control RSS. Individual increases ranged from 0.57 to 0.73 MiB with YJIT and 0.39 to 1.11 MiB without it. With YJIT, median CRuby allocations moved from 753,362.5 to 753,423.5 objects and GC time from 120.19 to 120.33 ms. The guard retains the original method for fallback, and both paths still construct a Ruby string for the caller. [Four-way comparison driver](../../script/spinel_template_path/compare.rb)

## Which code is large enough to matter?

In a separate instrumented process, CRuby reported **1,560 bytes** for this method's instruction sequence. Across 12 Rails gems, 12,598 distinct instruction sequences for directly defined methods accounted for **11.18 MiB** in total. The count used `RubyVM::InstructionSequence.of` and `ObjectSpace.memsize_of`, deduplicating by object identity. These shallow sizes omit nested code, application data, allocator slack and native mappings. They measure ownership and cannot predict how many resident pages a rewrite would release. [Ruby ObjectSpace size accounting](https://docs.ruby-lang.org/en/4.0/ObjectSpace.html#method-c-memsize_of)

Three potential shared data structures were also small in this app. The route matcher's transition-table collections occupied **33,520 bytes**, Journey's URI escape table **43,320 bytes**, and the inspected inflection rule collections **44,407 bytes**. Counting distinct arrays, hashes, strings and regexps in each structure gives little reason to move these tables across a native boundary to close an 18 MB gap. [Whole-process RSS results](100mb-rss.md)

The next trace found a 4 MiB table directly retained by CRuby and 30,050 interned strings attributed to Rouge at boot. Loading fewer lexer definitions saved 15.01 MiB after the reviewed workload. This provided a way to reduce resident memory using the existing Ruby implementations. [Worker ownership trace](worker-memory-ownership.md) · [On-demand lexer measurements](on-demand-lexers-and-parsers.md)

## Reproduce the experiment

Use the repository checkout and a Linux CRuby 4.x builder with the deployment's Ruby headers, architecture, libc, a C compiler and Make. Unpack the `spinel-2026.11.29.tar.xz` release asset into `SPINEL_TREE`. Its SHA-256 was `f596b6ffeac0dc0bca79830288774e0faa8102af7b8bb9723055ecb3c0647f8f`. With the target Rails bundle available, build and run the oracle in the builder. [Spinel release assets](https://github.com/matz/spinel/releases/tag/2026.11.29) · [Source digest and extraction](../../script/spinel_template_path/source.rb)

```sh
make -C "$SPINEL_TREE" -j1 COPT='-O0 -g0' bin/spinel
make -C "$SPINEL_TREE" -j2 lib/libspinel_rt_pic.a
view_file="$(bundle show actionview)/lib/action_view/template_path.rb"
ruby script/spinel_template_path/build.rb "$SPINEL_TREE" "$view_file" tmp/spinel-native
bundle exec ruby script/spinel_template_path/probe.rb tmp/spinel-native/spinel_template_path.so
```

The first Make invocation uses less memory to build the compiler. The extension and its position-independent runtime were compiled with GCC 14.2 and `-O2`. Copy the output shared object to `tmp/spinel-native` in the host checkout. Set `APP_IMAGE` to the same local image used for the approved release rehearsal below. The frozen path gem must be mounted at its original absolute path. Use a fresh evidence directory for each run. Its logs contain your private workload. [Prepare an approved rehearsal](release-0.5.0.md#repeat-with-your-app)

```sh
release_dir="$PWD/tmp/linux-rehearsal"
frozen_gem="$release_dir/rails_dependency_pruner"
mkdir -p tmp/spinel-evidence
docker run --rm --pull=never --network none --user 0:0 --entrypoint ruby \
  -e RAILS_ENV=production -e RACK_ENV=production -e BUNDLE_DEPLOYMENT=0 \
  -e SECRET_KEY_BASE_DUMMY=1 -v "$release_dir/application:/prepared:ro" \
  -v "$frozen_gem:$frozen_gem:ro" -v "$PWD/script/spinel_template_path:/study:ro" \
  -v "$PWD/tmp/spinel-native:/native:ro" -v "$PWD/tmp/spinel-evidence:/evidence" \
  "$APP_IMAGE" /study/compare.rb /native/spinel_template_path.so /evidence 8
```

The driver checks parity and counts native calls before measurement. It writes one row per fresh process to `comparison.json`. Set the last argument to `4` for the lower-memory comparison. [Deployment settings and traffic measurements](100mb-rss.md)
