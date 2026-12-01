# Runtime tracing and planner reference

## Runtime tracing

Prism gives repeatable source facts. Runtime data is separate evidence from a
specific workload.

Record runtime evidence during a test run:

```bash
RAILS_DEPENDENCY_PRUNER_RUNTIME_OUTPUT=tmp/rails_dependency_pruner_runtime.json \
RUBYOPT="-rrails_dependency_pruner/runtime_recorder" \
bin/rails test
```

For slower method-owner tracing:

```bash
RAILS_DEPENDENCY_PRUNER_TRACE_CALLS=1 \
RAILS_DEPENDENCY_PRUNER_RUNTIME_OUTPUT=tmp/rails_dependency_pruner_runtime.json \
RUBYOPT="-rrails_dependency_pruner/runtime_recorder" \
bin/rails test
```

For require/load caller tracing:

```bash
RAILS_DEPENDENCY_PRUNER_TRACE_REQUIRES=1 \
RAILS_DEPENDENCY_PRUNER_RUNTIME_OUTPUT=tmp/rails_dependency_pruner_runtime.json \
RUBYOPT="-rrails_dependency_pruner/runtime_recorder" \
bin/rails test
```

This records `require`, `require_relative`, and `load` events with caller and
phase fields. Literal Rails require/load events are merged back into the
planner as keep evidence for the constants defined by the loaded file.
Static literal `require`, `require_relative`, and `load` calls are also treated
as keep evidence. If a used Rails file requires another Rails file, the required
file is kept too. Receiver calls such as `params.require(:id)` and
`relation.load` are ignored because they are not Ruby load edges.

Runtime JSON includes a `limits` section and truncation flags for called methods,
require events, load events, and snapshots. Use
`RAILS_DEPENDENCY_PRUNER_MAX_CALLS`, `RAILS_DEPENDENCY_PRUNER_MAX_REQUIRE_EVENTS`,
`RAILS_DEPENDENCY_PRUNER_MAX_LOAD_EVENTS`, and
`RAILS_DEPENDENCY_PRUNER_MAX_SNAPSHOTS` to cap large workloads.
When `Rails.application` is available, runtime JSON also records capped
middleware and route summaries. Use `RAILS_DEPENDENCY_PRUNER_MAX_MIDDLEWARE` and
`RAILS_DEPENDENCY_PRUNER_MAX_ROUTES` to bound those sections.
Production approval rejects a profile when a disabled framework still appears in
recorded middleware or routes.
If early-boot or canary output JSON is passed through `--runtime-evidence`,
production approval also rejects unexpected runtime events.

For Ruby object type and Rails class instance sizes:

```bash
RAILS_DEPENDENCY_PRUNER_OBJECTSPACE=1 \
RAILS_DEPENDENCY_PRUNER_RUNTIME_OUTPUT=tmp/rails_dependency_pruner_runtime.json \
RUBYOPT="-rrails_dependency_pruner/runtime_recorder" \
bin/rails test
```

For boot/workload snapshots with process RSS and loaded features:

```bash
RAILS_DEPENDENCY_PRUNER_SNAPSHOTS=1 \
RAILS_DEPENDENCY_PRUNER_RUNTIME_OUTPUT=tmp/rails_dependency_pruner_runtime.json \
RUBYOPT="-rrails_dependency_pruner/runtime_recorder" \
bin/rails test
```

Or collect boot runtime evidence through the CLI:

```bash
bundle exec rails-dependency-pruner runtime collect \
  --app . \
  --coverage config/pruner_coverage.yml \
  --output tmp/rails_dependency_pruner_runtime.json
```

When `--coverage` has reviewed request paths, `runtime collect` initializes the
app and hits those paths with `Rack::MockRequest` before writing runtime
evidence. Pass `--command` when the app needs a custom logged-in or job/mail
coverage harness.

When `--rails-root` is omitted, the collector asks the app bundle for the
installed Rails framework gem paths and uses them to filter runtime features.
For a Rails checkout, add `--rails-root /path/to/rails`.

Apps can add explicit markers during a workload:

```ruby
RailsDependencyPruner::RuntimeRecorder.snapshot!("after_routes_load")
```

## Development engine configuration

Defaults:

- disabled unless `config.rails_dependency_pruner.enabled = true` or
  `RAILS_DEPENDENCY_PRUNER_ENABLED=1`
- reads `config/rails_dependency_pruner_profile.json`
- does not remove constants that are already loaded

Optional config:

```ruby
config.rails_dependency_pruner.enabled = true
config.rails_dependency_pruner.profile_path = Rails.root.join("config/pruner.json")
config.rails_dependency_pruner.force = false
```

`force = true` removes already-loaded constants before installing guards. Use it
only in throwaway experiments.

## How the planner recognizes Rails features

Rails DSL usage is treated as framework evidence. The catalog in
`config/rails_dependency_pruner/catalogs/rails_8_1.yml` maps calls such as
`has_one_attached`, `has_rich_text`, `queue_as`, `mail`, and `stream_from` to
framework constants that should stay reachable. Catalog entries also record
owned railties, required coverage sections, and negative rules that keep a
framework when boot-critical evidence is present.

Literal dynamic constant usage is also kept. Calls such as
`"ActionController::Base".constantize` and
`Object.const_get("ActiveRecord::Base")` become static keep evidence. Variable
constantization is reported in `dynamic_matches` as lower-confidence risk.

Rails config usage is boot-critical evidence. Settings such as
`config.active_storage.service`, `config.action_mailer.delivery_method`, and
`Rails.application.config.active_record.query_log_tags` become keep evidence and
are reported in `config_matches`.

Routes are scanned as framework evidence too. Route DSL calls keep Action Pack,
and route-specific hooks such as `mount ActionCable.server` or
`direct :rails_blob` are reported in `route_matches`.
