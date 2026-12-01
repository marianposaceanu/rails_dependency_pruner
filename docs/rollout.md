# rollout

Stage the boot shim in the app before collecting evidence. Leave the app's
original railtie requires in place. The shim skips approved framework loads
when enforcement is active. The separate `patch` command produces a permanent
source edit and has its own git rollback.

```bash
bundle exec rails-dependency-pruner shim --app . --patch tmp/integration.patch
git apply --check tmp/integration.patch && git apply tmp/integration.patch
```

Measure these staged sources. Generate a candidate profile and review the
coverage manifest. Use an isolated copy of the release and its own database
for workloads that write data.

## Deploy sequence

Start with shadow mode:

```bash
RAILS_DEPENDENCY_PRUNER_EARLY=1 \
RAILS_DEPENDENCY_PRUNER_MODE=shadow \
RAILS_DEPENDENCY_PRUNER_PROFILE=config/rails_dependency_pruner_profile.json \
RAILS_DEPENDENCY_PRUNER_EARLY_OUTPUT=tmp/pruner-shadow.json \
bundle exec puma
```

Shadow records would-block and would-lazy events without changing behavior.

Move to canary with the candidate profile ID and the strict event policy:

```bash
RAILS_DEPENDENCY_PRUNER_EARLY=1 \
RAILS_DEPENDENCY_PRUNER_MODE=canary \
RAILS_DEPENDENCY_PRUNER_PROFILE_ID=sha256:... \
RAILS_DEPENDENCY_PRUNER_EVENT_LOG=tmp/pruner-events.ndjson \
bundle exec puma
```

Canary applies the profile and fails on unexpected events according to the
profile policy.

Exercise the reviewed workloads in the canary, record the results, and rehearse a
restart with the disable switch. Run approval against the same candidate, manifest,
runtime evidence and measurement used for verification:

```bash
bundle exec rails-dependency-pruner approve --app . --profile config/rails_dependency_pruner_profile.json \
  --coverage config/pruner_coverage.yml --runtime-evidence tmp/runtime.json --measurement tmp/requests.json \
  --approved-by release-owner
```

If the manifest or sources change, regenerate the profile and repeat validation.
Ship the approved profile and coverage with the staged shim. `rollout --patch`
can copy these artifacts to their app paths. Use the **new approved profile ID**
for production:

```bash
RAILS_DEPENDENCY_PRUNER_EARLY=1 \
RAILS_DEPENDENCY_PRUNER_MODE=production \
RAILS_DEPENDENCY_PRUNER_PROFILE_ID=sha256:... \
bundle exec puma
```

The profile approval and id checks run while loading the early boot shim, before
later app boot code can mutate Rails state.

For a clustered server, collect summaries from the master and every worker.
Use `RAILS_DEPENDENCY_PRUNER_EARLY_OUTPUT=tmp/pruner-%p.json` for one summary
per PID. Event totals include all observed events. The default sample retains
up to 1,024 details per process. Configure that bound at process start with
`RAILS_DEPENDENCY_PRUNER_MAX_EVENT_SAMPLES`.

## gates

Do not roll forward unless:

- production approval has verifier errors `0`
- coverage, source, environment, bundle, runtime evidence, and measurement
  fingerprints match
- ablation marks the enabled transform set as usable
- request statuses match baseline and request errors are absent
- unexpected canary events are absent or explicitly handled by policy
- v2 coverage records reviewed canary duration or request volume
- rollback through `RAILS_DEPENDENCY_PRUNER_DISABLE=1` has been tested

## rollback

Set:

```bash
RAILS_DEPENDENCY_PRUNER_DISABLE=1
```

Restart every web and worker process with this setting. The staged application then uses its original Rails boot configuration.
