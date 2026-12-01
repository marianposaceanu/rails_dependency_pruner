# production readiness

Production use is app-specific. Build a deterministic profile, prove it against
coverage and runtime evidence, measure it, then ship only a reviewed patch.
Rails and app-shape support is tracked in `rails-version-support.md`.

## flow

```bash
bundle exec rails-dependency-pruner shim --app . --patch tmp/integration.patch
git apply --check tmp/integration.patch && git apply tmp/integration.patch
bundle exec rails-dependency-pruner doctor --app .
bundle exec rails-dependency-pruner coverage template --app . --write tmp/pruner-coverage.yml
```

Fill in the version 2 coverage manifest with the app's production workloads,
expected responses, memory target and latency limits. Run the following in the
release environment with the deployment's Ruby and Bundler settings.

```bash
export RAILS_ENV=production
bundle exec rails-dependency-pruner runtime collect --app . --coverage tmp/pruner-coverage.yml --output tmp/pruner-runtime.json
bundle exec rails-dependency-pruner plan --app . --profile tmp/pruner-profile.json --coverage tmp/pruner-coverage.yml --runtime-evidence tmp/pruner-runtime.json
```

Use `runtime collect --command` to exercise authenticated sessions, jobs, mailers
and other app-specific workloads. Run a pinned canary and rehearse a restart
with the disable switch. Record the observed results in the manifest, regenerate
the profile and exercise its new candidate ID. [Canary and rollback commands](rollout.md)

```bash
bundle exec rails-dependency-pruner measure --app . --profile tmp/pruner-profile.json --coverage tmp/pruner-coverage.yml --target environment --runs 5 --output tmp/pruner-environment.json
bundle exec rails-dependency-pruner measure --app . --profile tmp/pruner-profile.json --coverage tmp/pruner-coverage.yml --target requests --runs 5 --request-rounds 10 --output tmp/pruner-requests.json --markdown tmp/pruner-requests.md
bundle exec rails-dependency-pruner approve --app . --profile tmp/pruner-profile.json --coverage tmp/pruner-coverage.yml --runtime-evidence tmp/pruner-runtime.json --measurements tmp/pruner-environment.json,tmp/pruner-requests.json --approved-by release-owner
bundle exec rails-dependency-pruner rollout --app . --profile tmp/pruner-profile.json --coverage tmp/pruner-coverage.yml --patch tmp/pruner-rollout.patch
git apply --check tmp/pruner-rollout.patch && git apply tmp/pruner-rollout.patch
```

Review the patch in the app repo. Deploy it with the approved profile ID.

## rollout patch

Stage the inert shim first so the measured and deployed source fingerprints
match. After approval, the rollout patch installs the approved profile and its
reviewed coverage manifest. Restart with `RAILS_DEPENDENCY_PRUNER_DISABLE=1`
to run the original app configuration. See [the deployment sequence](rollout.md).

## production gates

A profile is ready only when:

- `approve` exits with verifier errors `0`
- the coverage digest in the profile matches the reviewed manifest
- coverage-bound measurement artifacts declare their target and name the same
  profile id, coverage digest, Rails env, and reviewed workload names, and
  request measurements cover the reviewed request paths
- measurement suites include both environment and request targets when separate
  artifacts are used
- source, environment, bundle, runtime evidence, and profile fingerprints match
- request, job, mail, storage, Action Text, cable, and task coverage covers the
  transforms
- lazy gems are classified in `config/rails_dependency_pruner/gem_policies.yml`
- lazy or stubbed integration gems have reviewed `external_integrations`
  production status
- canary event evidence passed through `--runtime-evidence` has no unexpected
  boot or request events
- v2 coverage records reviewed canary evidence with zero unexpected events and
  enough duration or request volume
- v2 coverage records reviewed rollback evidence with
  `rollback.disable_env_tested: true`
- RSS savings satisfy the app memory policy
- first request, p95, and p99 latency regressions satisfy the app policy
- request-target measurements keep the same status matrix as baseline and have
  no request errors or unexpected runtime events
- `safety_policy` keeps the generated fail-closed defaults
- the approved profile records `approved_at`, `approved_by`, verifier version,
  and verifier errors/warnings

Start with `RAILS_DEPENDENCY_PRUNER_MODE=canary`. Move to production only with a
matching `RAILS_DEPENDENCY_PRUNER_PROFILE_ID` and a rollback path through
`RAILS_DEPENDENCY_PRUNER_DISABLE=1`.
