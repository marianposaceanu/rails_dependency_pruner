# rails_dependency_pruner

Find out how much memory your Rails app can save by loading less code at boot, and what that change costs on the first request. The gem scans your app, observes the workloads you run, and produces a **profile** describing which frameworks and gems to keep, skip or load later. You can measure that profile before enabling it in production.

**Requires Ruby 4.x and Rails 8.x.** CI covers Rails 8.0 and 8.1. [Version support](docs/rails-version-support.md)

## What did it save on a real app?

In the v0.5.0 rehearsal, an isolated production Rails app used **14.24 MiB less memory per process after GC** and allocated **532,324 fewer objects**. It kept every Rails framework. The savings came from how it loaded code and handled requests.

| Median per process | Ordinary Rails | Approved profile |
| --- | ---: | ---: |
| RSS after requests, jobs, tasks and full GC | 160.97 MiB | **146.73 MiB** |
| Objects allocated through boot and that workload | 1,290,906 | 758,582 |
| Time spent in natural GC | 163.80 ms | 117.99 ms |
| First request in a separate request-only run | **1.25 ms** | 3.32 ms |
| Warm p95 in that run | 13.46 ms | **11.54 ms** |

Five fresh processes per side used Ruby 4.0.10, Rails 8.1.4.1 and the same GC settings on Linux arm64. All reviewed responses, jobs, tasks, rollout and restart rollback passed. This supports a controlled canary for this app. Live traffic, external delivery and worker memory at peak concurrency still need app-specific verification. [Release measurements and commands](docs/research/release-0.5.0.md) · [Two-worker Puma measurements on an earlier profile](docs/research/ruby-performance.md#what-changes-in-a-real-puma-cluster)

## How it works

<!-- Original ASCII diagrams using the directed-flow examples at https://asciidiagrams.github.io/ as a visual reference. -->

The planner combines three inputs. For example, a model that calls `has_one_attached` gives it a reason to keep Active Storage even if your test request never uploads a file.

```text
App source and configuration ----+
                                 |
Observed requests, jobs, tasks --+--> plan --> candidate profile
                                 |
Reviewed coverage manifest ------+
```

The coverage manifest describes the behavior you expect to preserve. Runtime evidence records what actually ran. Include the paths where work might move after boot, such as the first authenticated request, an upload or a background job. A workload can only reveal dependencies it exercises.

## Try it on your app

### 1. Install and inspect

Pin the release in your Gemfile, run `bundle install`, and commit the lockfile.

```ruby
gem "rails_dependency_pruner", github: "marianposaceanu/rails_dependency_pruner", tag: "v0.4.0"
```

From an isolated copy of the app with its own database, inspect the detected frameworks and generate a coverage manifest.

```sh
bundle exec rails-dependency-pruner doctor --app .
bundle exec rails-dependency-pruner coverage template --app . --write config/pruner_coverage.yml
```

Edit the manifest to list the requests, expected responses, jobs and integrations you will exercise. Set memory and latency limits that matter to your app. [Coverage examples](docs/coverage-manifest.md)

### 2. Stage the boot hook and build a profile

The boot hook lets the gem apply a profile during Rails startup. Review and apply its patch **before** collecting evidence so the measured source matches the release.

```sh
bundle exec rails-dependency-pruner shim --app . --patch tmp/pruner-shim.patch
git apply --check tmp/pruner-shim.patch && git apply tmp/pruner-shim.patch
```

Use the release's Ruby, bundle and production settings in the isolated copy. The collector boots the app and exercises the reviewed request paths. For authenticated sessions, jobs or mailers, pass your app's workload script with `runtime collect --command`.

```sh
export RAILS_ENV=production
bundle exec rails-dependency-pruner runtime collect --app . \
  --coverage config/pruner_coverage.yml --output tmp/runtime.json
bundle exec rails-dependency-pruner plan --app . \
  --coverage config/pruner_coverage.yml --runtime-evidence tmp/runtime.json
```

The plan is written to `config/rails_dependency_pruner_profile.json`. To inspect a decision, run `bundle exec rails-dependency-pruner explain ActiveStorage --profile config/rails_dependency_pruner_profile.json`.

For an app that retains Action Pack, two optional `plan` flags address different costs.

- `--warm-router` builds the Rails route matcher when routes have been drawn. This moves work ahead of the first production request.
- `--cache-static-paths` reuses filenames for reviewed GET and HEAD paths when Rails serves public files. It checks each path on disk every time. On one app the option saved about 20 allocations per warmed request. [Paired measurement and tradeoffs](docs/research/reviewed-request-paths.md)

For faster CRuby startup, `--precompiled-iseq` reads bytecode prebuilt by Bootsnap in the release image. On this app it saved 170 ms of Rails initialization and added 2.64 MiB of RSS after traffic. [Build command and paired results](docs/research/precompiled-rails-boot.md)

If you are reviewing optional Rails engines, `--noop-railties` can register empty Railties for Action Cable, Action Mailbox or Action Text when your manifest and the boot plan agree. Run the normal unpruned workload first. A healthy endpoint alone can miss disappearing routes. [Reviewed manifest example and six public Rails apps](docs/research/optional-railties.md)

### 3. Measure the same requests with and without the profile

```sh
bundle exec rails-dependency-pruner measure --app . \
  --profile config/rails_dependency_pruner_profile.json \
  --coverage config/pruner_coverage.yml --target requests \
  --runs 5 --request-rounds 10 \
  --output tmp/pruner-requests.json --markdown tmp/pruner-requests.md
```

Each variant starts in five fresh processes. Each process runs the request list ten times. Read the first-request latency alongside warmed latency to see whether faster boot moved work into the first request.

The CLI reports resident memory (RSS), allocations, live Ruby objects, collection counts and time spent in garbage collection (GC). It also measures how many objects a final full collection frees and how RSS changes across that collection. Estimates per 1,000 similar warmed requests use the rounds after the first. A failed boot or request assertion returns a nonzero exit status. [How to read the report](docs/measurement.md)

## Rollout and rollback

```text
shadow          Observe what the profile would change.
   |
   v
canary          Apply the candidate by ID. Exercise the reviewed workload.
   |
   v
approve         Check behavior, savings, latency and rollback evidence.
   |
   v
production      Deploy the reviewed patch. Start with the approved profile ID.
   |
   +-- rollback: set RAILS_DEPENDENCY_PRUNER_DISABLE=1 and restart
                 every web and worker process to restore ordinary Rails boot.
```

Rehearse the disable-and-restart step during the canary. Approval binds the profile to the app source, bundle and runtime settings used for verification. A change to those inputs calls for a new profile and measurements. [Production checklist](docs/production-readiness.md) · [Rollout commands](docs/rollout.md)

## Reference

The [research index](docs/research/README.md) links the experiments, measurements and primary sources behind the available options.

Run `bundle exec rails-dependency-pruner --help` for the full command list.

- [Runtime tracing, engine configuration and planner rules](docs/runtime-and-planner.md)
- [Profile format](docs/profile-schema.md) and [available changes to boot behavior](docs/transform-registry.md)
- [Lazy-loaded gems](docs/lazy-gems.md) and [Active Storage's Vips analyzer](docs/active-storage-vips-analyzer.md)
- [Lobsters benchmark and first-request tradeoff](docs/lobsters-ruby405-rails813.md)
